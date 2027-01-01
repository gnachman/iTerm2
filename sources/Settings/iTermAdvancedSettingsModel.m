//
//  iTermAdvancedSettingsModel.m
//  iTerm
//
//  Created by George Nachman on 3/18/14.
//
//

#import "iTermUserDefaults.h"
#import <Foundation/Foundation.h>

#if ITERM2_SHARED_ARC
#import "iTerm2SharedARC-Swift.h"
#endif

#import "NSApplication+iTerm.h"
#import "NSStringITerm.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermUserDefaultsObserver.h"
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>


NSString *const kAdvancedSettingIdentifier = @"kAdvancedSettingIdentifier";
NSString *const kAdvancedSettingType = @"kAdvancedSettingType";
NSString *const kAdvancedSettingDefaultValue = @"kAdvancedSettingDefaultValue";
NSString *const kAdvancedSettingDescription = @"kAdvancedSettingDescription";
NSString *const kAdvancedSettingSetter = @"kAdvancedSettingSetter";
NSString *const kAdvancedSettingGetter = @"kAdvancedSettingGetter";
NSString *const kAdvancedSettingOptions = @"kAdvancedSettingOptions";
NSString *const kAdvancedSettingCategory = @"kAdvancedSettingCategory";

NSString *const iTermAdvancedSettingsDidChange = @"iTermAdvancedSettingsDidChange";

// Settings are read on every thread (mutation queues, parser threads) and changed on whichever
// thread reloads them, so each value lives in an atomic slot that readers load without a lock.
typedef _Atomic(void *) iTermAdvancedSettingSlot;

static id iTermAdvancedSettingLoad(iTermAdvancedSettingSlot *slot) {
    return (__bridge id)atomic_load_explicit(slot, memory_order_acquire);
}

// A replaced value is never released: a reader may have loaded it and not retained it yet. Values
// are swapped only when they change, which happens when someone edits a setting, so few are kept.
static void iTermAdvancedSettingStore(iTermAdvancedSettingSlot *slot, id value) {
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static NSMutableArray *replaced;
    os_unfair_lock_lock(&lock);
    id current = iTermAdvancedSettingLoad(slot);
    if (current == value || [current isEqual:value]) {
        os_unfair_lock_unlock(&lock);
        return;
    }
    void *old = atomic_exchange_explicit(slot, (__bridge_retained void *)value, memory_order_acq_rel);
    if (old) {
        if (!replaced) {
            replaced = [NSMutableArray array];
        }
        [replaced addObject:(__bridge_transfer id)old];
    }
    os_unfair_lock_unlock(&lock);
}

static inline BOOL iTermAdvancedSettingsModelTransformBool(id object) {
    return [object boolValue];
}

static inline id iTermAdvancedSettingsModelInverseTransformBool(BOOL value) {
    return @(value);
}

static inline const BOOL *iTermAdvancedSettingsModelTransformOptionalBool(id object) {
    if (object == nil) {
        return nil;
    } else if ([object boolValue]) {
        static BOOL yes = YES;
        return &yes;
    } else {
        static BOOL no = NO;
        return &no;
    }
}

static inline id iTermAdvancedSettingsModelInverseTransformOptionalBool(const BOOL *value) {
    if (value == nil) {
        return nil;
    } else if (*value) {
        return @YES;
    } else {
        return @NO;
    }
}

static inline int iTermAdvancedSettingsModelTransformInt(id object) {
    return [object intValue];
}

static inline id iTermAdvancedSettingsModelInverseTransformInt(int value) {
    return @(value);
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
static inline int iTermAdvancedSettingsModelTransformNonnegativeInt(id object) {
    int value = [object intValue];
    return MAX(0, value);
}
#pragma clang diagnostic pop

static inline double iTermAdvancedSettingsModelTransformFloat(id object) {
    return [object doubleValue];
}

static inline id iTermAdvancedSettingsModelInverseTransformFloat(double value) {
    return @(value);
}

static inline NSString *iTermAdvancedSettingsModelTransformString(id object) {
    return object;
}

static inline id iTermAdvancedSettingsModelInverseTransformString(NSString *value) {
    return value;
}

// name: A token uniquely identifying the property. It is the same as the name of the method to fetch its value.
// podtype: The data type. For example, BOOL or NSString *
// type: The iTermAdvancedSettingType enum value
// default: The default value, such as YES or @"foo". Nonnil.
// transformation: Name of a function (as a token) that converts podtype to id
// inverseTransformation: Name of a function (as a token) that converts id to podtype
// Nothing calls advancedSettingsModelDictionary_<name> or load_<name> by name: +enumerateMethods:
// finds them by prefix in the class's method list, so a port must keep every one as a class
// method with that selector. The user-defaults key is the name with its first letter capitalized,
// so renaming a setting renames its stored key. default is evaluated each time the dictionary
// method runs and each time load_ runs with nothing stored. sAdvancedSetting_<name> is also
// referenced by name outside the macro (+updateSettingsForUnitTestsIfNeeded).
#define DEFINE_BOILERPLATE(name, podtype, type, default, category, description, transformation, inverseTransformation) \
static iTermAdvancedSettingSlot sAdvancedSetting_##name; \
+ (NSDictionary *)advancedSettingsModelDictionary_##name { \
    return @{ kAdvancedSettingIdentifier: [@#name stringByCapitalizingFirstLetter], \
              kAdvancedSettingType: @(type), \
              kAdvancedSettingDefaultValue: inverseTransformation(default) ?: [NSNull null], \
              kAdvancedSettingCategory: category, \
              kAdvancedSettingDescription: description }; \
} \
+ (NSString *)name##UserDefaultsKey { \
    NSString *theIdentifier = [@#name stringByCapitalizingFirstLetter]; \
    return theIdentifier; \
} \
+ (NSString *)load_##name { \
    NSString *key = [self name##UserDefaultsKey]; \
    id valueFromUserDefaults = [[iTermUserDefaults userDefaults] objectForKey:key]; \
    iTermAdvancedSettingStore(&sAdvancedSetting_##name, valueFromUserDefaults ?: inverseTransformation(default)); \
    return key; \
} \
+ (podtype)name { \
    return transformation(iTermAdvancedSettingLoad(&sAdvancedSetting_##name)); \
}

// See DEFINE_BOILERPLATE.
// capitalizedName: Same as name but with the first letter capitalized so it looks nice in +setFoo:.
// The setter writes the key @#capitalizedName, while load_ reads name capitalized at run time by
// stringByCapitalizingFirstLetter. They are the same key only because every use passes a matching
// capitalizedName; nothing checks it.
#define DEFINE_SETTABLE_BOILERPLATE(name, capitalizedName, podtype, type, default, category, description, transformation, inverseTransformation) \
DEFINE_BOILERPLATE(name, podtype, type, default, category, description, transformation, inverseTransformation) \
+ (void)set##capitalizedName :(podtype)newValue { \
    id object = inverseTransformation(newValue); \
    iTermAdvancedSettingStore(&sAdvancedSetting_##name, object); \
    [[iTermUserDefaults userDefaults] setObject:object forKey:@#capitalizedName]; \
}

#if ITERM2_SHARED_ARC

// object_<name> and setFromObject_<capitalizedName>: are named only in the strings this stores in
// the dictionary; iTermAdvancedSettingsViewController.m turns them into selectors. The values live
// in the Swift class iTermSecureUserDefaults, whose @objc members defaultValue_<name>, <name> and
// set<capitalizedName>: have these expansions as their only Objective-C callers.
#define DEFINE_SECURE_BOILERPLATE(name, capitalizedName, podtype, type, category, description, transformation, inverseTransformation) \
static iTermAdvancedSettingSlot sAdvancedSetting_##name; \
+ (NSDictionary *)advancedSettingsModelDictionary_##name { \
    podtype defaultValue = iTermSecureUserDefaults.instance.defaultValue_##name; \
    return @{ kAdvancedSettingIdentifier: [@#name stringByCapitalizingFirstLetter], \
              kAdvancedSettingType: @(type), \
              kAdvancedSettingDefaultValue: inverseTransformation(defaultValue) ?: [NSNull null], \
              kAdvancedSettingCategory: category, \
              kAdvancedSettingDescription: description, \
              kAdvancedSettingSetter: [NSString stringWithFormat:@"setFromObject_%s:", #capitalizedName], \
              kAdvancedSettingGetter: [NSString stringWithFormat:@"object_%s", #name], \
            }; \
} \
+ (NSString *)name##UserDefaultsKey { \
    NSString *theIdentifier = [@#name stringByCapitalizingFirstLetter]; \
    return theIdentifier; \
} \
+ (NSString *)load_##name { \
    NSString *key = [self name##UserDefaultsKey]; \
    podtype valueFromUserDefaults = [[iTermSecureUserDefaults instance] name]; \
    iTermAdvancedSettingStore(&sAdvancedSetting_##name, inverseTransformation(valueFromUserDefaults)); \
    return key; \
} \
+ (podtype)name { \
    return transformation(iTermAdvancedSettingLoad(&sAdvancedSetting_##name)); \
} \
+ (id)object_##name { \
    return iTermAdvancedSettingLoad(&sAdvancedSetting_##name); \
} \
+ (void)set##capitalizedName :(podtype)newValue { \
    [[iTermSecureUserDefaults instance] set##capitalizedName :newValue]; \
    [self load_##name]; \
} \
+ (id)setFromObject_##capitalizedName :(id)newValue { \
    [[iTermSecureUserDefaults instance] set##capitalizedName :transformation(newValue)]; \
    [self load_##name]; \
    return iTermAdvancedSettingLoad(&sAdvancedSetting_##name); \
}


#define DEFINE_SECURE_BOOL(name, capitalizedName, theCategory, theDescription) \
DEFINE_SECURE_BOILERPLATE(name, capitalizedName, BOOL, kiTermAdvancedSettingTypeBoolean, theCategory, theDescription, iTermAdvancedSettingsModelTransformBool, iTermAdvancedSettingsModelInverseTransformBool)

#define DEFINE_SECURE_STRING(name, capitalizedName, theCategory, theDescription) \
DEFINE_SECURE_BOILERPLATE(name, capitalizedName, NSString *, kiTermAdvancedSettingTypeString, theCategory, theDescription, iTermAdvancedSettingsModelTransformString, iTermAdvancedSettingsModelInverseTransformString)
// NOTE: To add more secure types, you'll need to modify iTermAdvancedSettingsViewController.m to
// call the appropriate getter & setter and, afterwards, update the UI with the return value of the setter
// since setting can fail.
#endif  // ITERM2_SHARED_ARC

#define DEFINE_BOOL(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, BOOL, kiTermAdvancedSettingTypeBoolean, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformBool, iTermAdvancedSettingsModelInverseTransformBool)

// Identical to the definition just above. An identical redefinition is legal and changes nothing.
#define DEFINE_BOOL(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, BOOL, kiTermAdvancedSettingTypeBoolean, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformBool, iTermAdvancedSettingsModelInverseTransformBool)

#define DEFINE_SETTABLE_BOOL(name, capitalizedName, theDefault, theCategory, theDescription) \
DEFINE_SETTABLE_BOILERPLATE(name, capitalizedName, BOOL, kiTermAdvancedSettingTypeBoolean, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformBool, iTermAdvancedSettingsModelInverseTransformBool)

#define DEFINE_OPTIONAL_BOOL(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, const BOOL *, kiTermAdvancedSettingTypeOptionalBoolean, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformOptionalBool, iTermAdvancedSettingsModelInverseTransformOptionalBool)

#define DEFINE_SETTABLE_OPTIONAL_BOOL(name, capitalizedName, theDefault, theCategory, theDescription) \
DEFINE_SETTABLE_BOILERPLATE(name, capitalizedName, const BOOL *, kiTermAdvancedSettingTypeOptionalBoolean, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformOptionalBool, iTermAdvancedSettingsModelInverseTransformOptionalBool)

#define DEFINE_INT(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, int, kiTermAdvancedSettingTypeInteger, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformInt, iTermAdvancedSettingsModelInverseTransformInt)

#define DEFINE_SETTABLE_INT(name, capitalizedName, theDefault, theCategory, theDescription) \
DEFINE_SETTABLE_BOILERPLATE(name, capitalizedName, int, kiTermAdvancedSettingTypeInteger, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformInt, iTermAdvancedSettingsModelInverseTransformInt)

#define DEFINE_NONNEGATIVE_INT(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, int, kiTermAdvancedSettingTypeInteger, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformNonnegativeInt, iTermAdvancedSettingsModelInverseTransformInt)

// Unused, and it would not compile if used: iTermAdvancedSettingsModelTransformOptionalInt and
// iTermAdvancedSettingsModelInverseTransformOptionalInt do not exist.
#define DEFINE_OPTIONAL_INT(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, int *, kiTermAdvancedSettingTypeOptionalInteger, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformOptionalInt, iTermAdvancedSettingsModelInverseTransformOptionalInt)

// An integer setting presented as a popup button. theDefault is the default
// integer value. theOptions is an NSArray<NSString *> * of option titles; the
// stored value is the index of the selected title. Because the value is just an
// int, a setting that used to be DEFINE_BOOL migrates transparently (NO=0, YES=1).
// This does not expand DEFINE_BOILERPLATE but repeats its hidden contract (methods found by
// prefix, key from the name, static slot), so a change to one must be mirrored in the other.
#define DEFINE_INT_ENUM(name, theDefault, theOptions, theCategory, theDescription) \
static iTermAdvancedSettingSlot sAdvancedSetting_##name; \
+ (NSDictionary *)advancedSettingsModelDictionary_##name { \
    return @{ kAdvancedSettingIdentifier: [@#name stringByCapitalizingFirstLetter], \
              kAdvancedSettingType: @(kiTermAdvancedSettingTypeIntEnum), \
              kAdvancedSettingDefaultValue: @(theDefault), \
              kAdvancedSettingCategory: theCategory, \
              kAdvancedSettingDescription: theDescription, \
              kAdvancedSettingOptions: theOptions }; \
} \
+ (NSString *)name##UserDefaultsKey { \
    return [@#name stringByCapitalizingFirstLetter]; \
} \
+ (NSString *)load_##name { \
    NSString *key = [self name##UserDefaultsKey]; \
    id valueFromUserDefaults = [[iTermUserDefaults userDefaults] objectForKey:key]; \
    iTermAdvancedSettingStore(&sAdvancedSetting_##name, valueFromUserDefaults ?: @(theDefault)); \
    return key; \
} \
+ (int)name { \
    return [iTermAdvancedSettingLoad(&sAdvancedSetting_##name) intValue]; \
}

#define DEFINE_FLOAT(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, double, kiTermAdvancedSettingTypeFloat, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformFloat, iTermAdvancedSettingsModelInverseTransformFloat)

#define DEFINE_SETTABLE_FLOAT(name, capitalizedName, theDefault, theCategory, theDescription) \
DEFINE_SETTABLE_BOILERPLATE(name, capitalizedName, double, kiTermAdvancedSettingTypeFloat, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformFloat, iTermAdvancedSettingsModelInverseTransformFloat)

#define DEFINE_STRING(name, theDefault, theCategory, theDescription) \
DEFINE_BOILERPLATE(name, NSString *, kiTermAdvancedSettingTypeString, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformString, iTermAdvancedSettingsModelInverseTransformString)

#define DEFINE_SETTABLE_STRING(name, capitalizedName, theDefault, theCategory, theDescription) \
DEFINE_SETTABLE_BOILERPLATE(name, capitalizedName, NSString *, kiTermAdvancedSettingTypeString, theDefault, theCategory, theDescription, iTermAdvancedSettingsModelTransformString, iTermAdvancedSettingsModelInverseTransformString)

#pragma mark -

// Nothing calls deprecated_<name>: +settingIsDeprecated: builds the selector from the setting's
// name and tests it with respondsToSelector:, and +enumerateDictionaries: then leaves the setting
// out of the settings UI. The getter and stored key still work.
#define DEFINE_DEPRECATED_STRING(name, theDefault, theCategory, theDescription) DEFINE_STRING(name, theDefault, theCategory, theDescription); + (BOOL)deprecated_##name { return YES; }
// Convenience default value for boolean settings that are on for beta users.
#if BETA
#define YES_IF_BETA_ELSE_NO YES
#else
#define YES_IF_BETA_ELSE_NO NO
#endif

#pragma mark - Custom Defaults

BOOL UseSystemCursorWhenPossibleDefault(void) {
    return YES;
}

// Returns a number in [0, 100) for this install, chosen at random the first time and stored under
// `key` so the install stays in or out of a staged rollout across launches. Give each rollout its
// own key so that different rollouts reach different users.
static NSInteger iTermStagedRolloutBucket(NSString *key) {
    NSUserDefaults *userDefaults = [iTermUserDefaults userDefaults];
    NSNumber *stored = [NSNumber castFrom:[userDefaults objectForKey:key]];
    if (stored && stored.integerValue >= 0 && stored.integerValue < 100) {
        return stored.integerValue;
    }
    const NSInteger bucket = arc4random_uniform(100);
    [userDefaults setInteger:bucket forKey:key];
    return bucket;
}

// On for beta users and for a percentage of everyone else.
static BOOL UseTaskIOMonitorsDefault(void) {
    static const NSInteger rolloutPercent = 1;
    static BOOL value;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        value = YES_IF_BETA_ELSE_NO || iTermStagedRolloutBucket(@"NoSyncRolloutBucketUseTaskIOMonitors") < rolloutPercent;
    });
    return value;
}

#pragma mark - iTermAdvancedSettingsModel

@implementation iTermAdvancedSettingsModel

+ (void)enumerateMethods:(void (^)(Method method, SEL selector))block {
    unsigned int methodCount = 0;
    Method *methods = class_copyMethodList(object_getClass([iTermAdvancedSettingsModel class]), &methodCount);
    for (unsigned int i = 0; i < methodCount; i++) {
        Method method = methods[i];
        SEL selector = method_getName(method);
        block(method, selector);
    }
    free(methods);
}

+ (void)enumerateDictionaries:(void (^)(NSDictionary *))block {
    [self enumerateMethods:^(Method method, SEL selector) {
        NSString *name = NSStringFromSelector(selector);
        NSString *prefix = @"advancedSettingsModelDictionary_";
        if ([name hasPrefix:prefix] && ![self settingIsDeprecated:[name stringByRemovingPrefix:prefix]]) {
            NSDictionary *(*impl)(id, SEL) = (NSDictionary *(*)(id, SEL))method_getImplementation(method);
            NSDictionary *dict = impl(self, selector);
            block(dict);
        }
    }];
}

+ (BOOL)settingIsDeprecated:(NSString *)name {
    NSString *string = [@"deprecated_" stringByAppendingString:name];
    SEL selector = NSSelectorFromString(string);
    return [self respondsToSelector:selector];
}
#pragma mark Tabs

#define SECTION_TABS @"Tabs"

DEFINE_BOOL(openProfilesInNewWindow, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openProfilesInNewWindow", nil, [NSBundle mainBundle], @"Choosing a profile from the “Profiles” menu opens a new window.\nYou must restart iTerm2 after changing this setting for it to take effect.", @"Advanced setting: openProfilesInNewWindow"));
DEFINE_BOOL(useUnevenTabs, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useUnevenTabs", nil, [NSBundle mainBundle], @"Uneven tab widths allowed.", @"Advanced setting: useUnevenTabs"));
DEFINE_INT(minTabWidth, 75, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minTabWidth", nil, [NSBundle mainBundle], @"Minimum tab width when using uneven tab widths.", @"Advanced setting: minTabWidth"));
DEFINE_INT(minCompactTabWidth, 60, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minCompactTabWidth", nil, [NSBundle mainBundle], @"Minimum tab width when using uneven tab widths for compact tabs.", @"Advanced setting: minCompactTabWidth"));
DEFINE_INT(optimumTabWidth, 175, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.optimumTabWidth", nil, [NSBundle mainBundle], @"Preferred tab width when tabs are equally sized.", @"Advanced setting: optimumTabWidth"));
DEFINE_INT(scrollableTabWidth, 120, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.scrollableTabWidth", nil, [NSBundle mainBundle], @"Tab width when the tab bar is scrollable.\nUsed as the fixed width when tabs are equally sized, and as the minimum width when uneven tab widths are allowed.", @"Advanced setting: scrollableTabWidth"));
DEFINE_BOOL(moveLeftAfterClosingTab, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.moveLeftAfterClosingTab", nil, [NSBundle mainBundle], @"Select the tab to the left when closing a tab?\nIf disabled, the tab to the right of the closing tab will be selected.", @"Advanced setting: moveLeftAfterClosingTab"));
DEFINE_BOOL(navigatePanesInReadingOrder, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.navigatePanesInReadingOrder", nil, [NSBundle mainBundle], @"Next Pane and Previous Pane commands use reading order, not the time of last use.", @"Advanced setting: navigatePanesInReadingOrder"));
DEFINE_FLOAT(tabAutoShowHoldTime, 1.0, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tabAutoShowHoldTime", nil, [NSBundle mainBundle], @"How long in seconds to show tabs in fullscreen.\nThe tab bar appears briefly in fullscreen when the number of tabs changes or you switch tabs. This setting gives the time in seconds for it to remain visible.", @"Advanced setting: tabAutoShowHoldTime"));
DEFINE_FLOAT(tabFlashAnimationDuration, 0.25, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tabFlashAnimationDuration", nil, [NSBundle mainBundle], @"Animation duration for fade in/out animation of tabs in full screen, in seconds.", @"Advanced setting: tabFlashAnimationDuration"))
DEFINE_BOOL(allowDragOfTabIntoNewWindow, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowDragOfTabIntoNewWindow", nil, [NSBundle mainBundle], @"Allow a tab to be dragged and dropped outside any existing tab bar to create a new window.", @"Advanced setting: allowDragOfTabIntoNewWindow"));
DEFINE_BOOL(allowDragOnAddTabButton, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowDragOnAddTabButton", nil, [NSBundle mainBundle], @"Allow dragging window by the Add Tab button in the tab bar?", @"Advanced setting: allowDragOnAddTabButton"));
DEFINE_INT(minimumTabDragDistance, 10, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimumTabDragDistance", nil, [NSBundle mainBundle], @"How far must the mouse move before a tab drag is initiated?\nYou must restart iTerm2 after changing this setting for it to take effect.", @"Advanced setting: minimumTabDragDistance"));
DEFINE_BOOL(tabTitlesUseSmartTruncation, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tabTitlesUseSmartTruncation", nil, [NSBundle mainBundle], @"Use “smart truncation” for tab titles.\nIf a tab‘s title is too long to fit, ellipsize the start of the title if more tabs have unique suffixes than prefixes in a given window.", @"Advanced setting: tabTitlesUseSmartTruncation"));
DEFINE_BOOL(middleClickClosesTab, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.middleClickClosesTab", nil, [NSBundle mainBundle], @"Should middle-click on a tab in the tab bar close the tab?", @"Advanced setting: middleClickClosesTab"));
DEFINE_FLOAT(coloredSelectedTabOutlineStrength, 0.5, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.coloredSelectedTabOutlineStrength", nil, [NSBundle mainBundle], @"How prominent should the outline around the selected tab be drawn when there are colored tabs in a window?\nTakes a value in 0 to 3, where 0 means no outline and 3 means a very prominent outline.", @"Advanced setting: coloredSelectedTabOutlineStrength"));
DEFINE_FLOAT(minimalEdgeDragSize, 12, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalEdgeDragSize", nil, [NSBundle mainBundle], @"In the Minimal theme, you can move the window by dragging starting in a region on the edge near the window border. This gives the size of that region.", @"Advanced setting: minimalEdgeDragSize"));
DEFINE_INT(pinnedTabWidth, 64, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pinnedTabWidth", nil, [NSBundle mainBundle], @"Width of pinned tabs in pixels.", @"Advanced setting: pinnedTabWidth"));
DEFINE_FLOAT(compactEdgeDragSize, 10, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.compactEdgeDragSize", nil, [NSBundle mainBundle], @"In the Compact theme, you can move the window by dragging starting in a region on the edge near the window border. This gives the size of that region.", @"Advanced setting: compactEdgeDragSize"));
DEFINE_FLOAT(minimalTabStyleBackgroundColorDifference, 0.05, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalTabStyleBackgroundColorDifference", nil, [NSBundle mainBundle], @"In the Minimal theme, how different should the background color of the selected tab be from the others?\nTakes a value in 0 to 1, where 0 is no difference and 1 very different.", @"Advanced setting: minimalTabStyleBackgroundColorDifference"));
DEFINE_FLOAT(minimalTabStyleOutlineStrength, 0.2, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalTabStyleOutlineStrength", nil, [NSBundle mainBundle], @"In the Minimal theme, how prominent should the tab outline be?\nTakes a value in 0 to 1, where 0 is invisible and 1 is very prominent", @"Advanced setting: minimalTabStyleOutlineStrength"));
DEFINE_FLOAT(minimalSplitPaneDividerProminence, 0.15, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalSplitPaneDividerProminence", nil, [NSBundle mainBundle], @"In the Minimal theme, how prominent should split pane dividers be?\nTakes a value in 0 to 1, where 0 is invisible and 1 is very prominent", @"Advanced setting: minimalSplitPaneDividerProminence"));
DEFINE_FLOAT(coloredUnselectedTabTextProminence, 0.5, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.coloredUnselectedTabTextProminence", nil, [NSBundle mainBundle], @"How prominent should the text in a non-selected tab be when there are colored tabs in a window?\nTakes a value in 0 to 1, the alpha value.", @"Advanced setting: coloredUnselectedTabTextProminence"));
DEFINE_FLOAT(minimalTextLegibilityAdjustment, 1.0, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalTextLegibilityAdjustment", nil, [NSBundle mainBundle], @"How much should contrast be increased for text in tabs in the Minimal theme?\nChoose a value larger than 1 to increase contrast. Values between 0 and 1 have less contrast than the default.", @"Advanced setting: minimalTextLegibilityAdjustment"));
DEFINE_BOOL(minimalTabStyleTreatLeftInsetAsPartOfFirstTab, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalTabStyleTreatLeftInsetAsPartOfFirstTab", nil, [NSBundle mainBundle], @"In the Minimal theme, should the area left of the tab bar be treated as part of the first tab?", @"Advanced setting: minimalTabStyleTreatLeftInsetAsPartOfFirstTab"));
DEFINE_FLOAT(compactMinimalTabBarHeight, 38, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.compactMinimalTabBarHeight", nil, [NSBundle mainBundle], @"Tab bar height (points) for the Minimal theme.\nThe default is 38. Use 22 to match the compact theme's height.", @"Advanced setting: compactMinimalTabBarHeight"));
DEFINE_SETTABLE_FLOAT(defaultTabBarHeight, DefaultTabBarHeight, 24, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.defaultTabBarHeight", nil, [NSBundle mainBundle], @"Default tab bar height\nThis does not affect the minimal or compact themes. On macOS 26 Tahoe-style tabs, the top (horizontal) tab bar uses the system height and ignores this setting; left/right (vertical) tabs use max(26, this value) for each tab’s height.", @"Advanced setting: defaultTabBarHeight"))
DEFINE_BOOL(doubleClickTabToEdit, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.doubleClickTabToEdit", nil, [NSBundle mainBundle], @"Should double-clicking a tab open a window to edit its title?", @"Advanced setting: doubleClickTabToEdit"));
DEFINE_BOOL(duplicatedTabsOpenAdjacentToOriginal, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.duplicatedTabsOpenAdjacentToOriginal", nil, [NSBundle mainBundle], @"When you duplicate a tab, should the copy open immediately to the right of the original tab?\nWhen disabled, duplicated tabs follow the general “New tabs are added” placement setting instead.", @"Advanced setting: duplicatedTabsOpenAdjacentToOriginal"));
DEFINE_FLOAT(minimumTabLabelWidth, 35, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimumTabLabelWidth", nil, [NSBundle mainBundle], @"Minimum width for tab labels.\nThe activity/bell icon will be hidden when the space for the label drops below this size (in points)", @"Advanced setting: minimumTabLabelWidth"));
DEFINE_BOOL(disregardDockSettingToOpenTabsInsteadOfWindows, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disregardDockSettingToOpenTabsInsteadOfWindows", nil, [NSBundle mainBundle], @"Ignore System Settings > Dock > Prefer tabs when opening documents?\nWhen set to No, asking to open a window will open a tab instead when system settings is configured to prefer tabs over windows. When set to Yes, asking to open a window may open a tab instead.", @"Advanced setting: disregardDockSettingToOpenTabsInsteadOfWindows"));
DEFINE_BOOL(convertTabDragToWindowDragForSolitaryTabInCompactOrMinimalTheme, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.convertTabDragToWindowDragForSolitaryTabInCompactOrMinimalTheme", nil, [NSBundle mainBundle], @"In the Minimal and Compact themes when there is a single tab and the tab bar is visible, should dragging the tab bar move the window?\nThis also affects windows without titlebars in any theme.", @"Advanced setting: convertTabDragToWindowDragForSolitaryTabInCompactOrMinimalTheme"));
DEFINE_BOOL(highVisibility, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.highVisibility", nil, [NSBundle mainBundle], @"High Contrast modes maximize visibility.\nWhen enabled, the dark high-contrast theme emphasizes visibility over beauty.", @"Advanced setting: highVisibility"));
DEFINE_BOOL(drawBottomLineForHorizontalTabBar, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.drawBottomLineForHorizontalTabBar", nil, [NSBundle mainBundle], @"Draw bottom line for horizontal tabbar in Regular, Dark and Light theme?", @"Advanced setting: drawBottomLineForHorizontalTabBar"));
DEFINE_BOOL(disableTabBarTooltips, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableTabBarTooltips", nil, [NSBundle mainBundle], @"Disable tab bar tooltips?", @"Advanced setting: disableTabBarTooltips"));
DEFINE_BOOL(useCustomTabBarFontSize, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useCustomTabBarFontSize", nil, [NSBundle mainBundle], @"Use custom font size for tab labels?\nSee also advanced setting “Custom tab label font size”.", @"Advanced setting: useCustomTabBarFontSize"));
DEFINE_FLOAT(customTabBarFontSize, 11.0, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.customTabBarFontSize", nil, [NSBundle mainBundle], @"Custom tab label font size\nFor this to take effect, turn on “Use custom font size for tab labels?”.", @"Advanced setting: customTabBarFontSize"));
DEFINE_FLOAT(minimalSelectedTabUnderlineProminence, 1, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalSelectedTabUnderlineProminence", nil, [NSBundle mainBundle], @"Prominence of selected tab underline indicator in the Minimal theme when there is at least one colored tab.", @"Advanced setting: minimalSelectedTabUnderlineProminence"));
DEFINE_BOOL(allowInteractiveSwipeBetweenTabs, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowInteractiveSwipeBetweenTabs", nil, [NSBundle mainBundle], @"Allow two-finger interactive swipe between tabs?\nThe system preference Trackpad > More Gestures > Swipe between pages controls this globally. When “swipe with two fingers” is enabled, you can change this setting to “No” to prevent swiping between tabs in iTerm2.", @"Advanced setting: allowInteractiveSwipeBetweenTabs"));
DEFINE_BOOL(selectsTabsOnMouseDown, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.selectsTabsOnMouseDown", nil, [NSBundle mainBundle], @"Select tabs on mouse-down?\nChanging this setting will not affect existing windows.", @"Advanced setting: selectsTabsOnMouseDown"));
DEFINE_FLOAT(minimalDeslectedColoredTabAlpha, 0.5, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimalDeslectedColoredTabAlpha", nil, [NSBundle mainBundle], @"Alpha value for tab color for non-selected colored tabs in the Minimal theme.\nMust be between 0 and 1.", @"Advanced setting: minimalDeslectedColoredTabAlpha"));
DEFINE_STRING(tabColorMenuOptions, @"#fb6b62 #f6ac47 #f0dc4f #b5d749 #5fa3f8 #c18ed9 #787878", SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tabColorMenuOptions", nil, [NSBundle mainBundle], @"Colors for tab color menu item.\nSpace delimited strings like #rrggbb or #rgb in sRGB color space. If the P3 color space is available, you can use strings like: p3#RRRRGGGGBBBB", @"Advanced setting: tabColorMenuOptions"));
DEFINE_BOOL(removeAddTabButton, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.removeAddTabButton", nil, [NSBundle mainBundle], @"Remove the “new tab” button from horizontal tab bars?", @"Advanced setting: removeAddTabButton"));
DEFINE_BOOL(addTabButtonUsesCurrentProfile, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.addTabButtonUsesCurrentProfile", nil, [NSBundle mainBundle], @"Should the “new tab” button in the tab bar use the current session’s profile?\nWhen enabled, clicking the “+” button opens a new tab with the current session’s profile instead of the default profile.", @"Advanced setting: addTabButtonUsesCurrentProfile"));
DEFINE_FLOAT(lightModeInactiveTabDarkness, 0.07, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.lightModeInactiveTabDarkness", nil, [NSBundle mainBundle], @"Darkness (in [0…1]) for non-selected tabs in non-Minimal theme in light mode.", @"Advanced setting: lightModeInactiveTabDarkness"));
DEFINE_FLOAT(darkModeInactiveTabDarkness, 0.5, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.darkModeInactiveTabDarkness", nil, [NSBundle mainBundle], @"Darkness (in [0…1]) for non-selected tabs in non-Minimal theme in dark mode.", @"Advanced setting: darkModeInactiveTabDarkness"));
DEFINE_BOOL(saveProfilesToRecentDocuments, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.saveProfilesToRecentDocuments", nil, [NSBundle mainBundle], @"Add items to Recents (in the dock icon's menu) to reopen recently used profiles as tabs?", @"Advanced setting: saveProfilesToRecentDocuments"))
DEFINE_BOOL(placeTabsInTitlebarAccessoryInFullScreen, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.placeTabsInTitlebarAccessoryInFullScreen", nil, [NSBundle mainBundle], @"Place the tabbar in the window's titlebar in full screen mode (macOS 13+ only)?\nThis can be disabled to work around a bug in macOS where tabs may not be visible in full screen.", @"Advanced setting: placeTabsInTitlebarAccessoryInFullScreen"));
DEFINE_BOOL(defaultIconsUsingLetters, YES, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.defaultIconsUsingLetters", nil, [NSBundle mainBundle], @"Use the running command's first letter as the tab's default icon if there isn't a built in one.\nThis takes effect when tabs are configured to use built-in icons.", @"Advanced setting: defaultIconsUsingLetters"));
DEFINE_BOOL(tabCloseButtonsAlwaysVisible, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tabCloseButtonsAlwaysVisible", nil, [NSBundle mainBundle], @"Should tab close buttons always remain visible?", @"Advanced setting: tabCloseButtonsAlwaysVisible"));
DEFINE_BOOL(useSequoiaStyleTabs, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useSequoiaStyleTabs", nil, [NSBundle mainBundle], @"Use Sequoia-style tabs in Tahoe and later?", @"Advanced setting: useSequoiaStyleTabs"));
DEFINE_BOOL(useTahoeStyleTabs, NO, SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useTahoeStyleTabs", nil, [NSBundle mainBundle], @"Use Tahoe-style tabs on macOS 27 and later?", @"Advanced setting to use the tab appearance from macOS 26 Tahoe"));
DEFINE_STRING(splitPaneSourceFillColor, @"#008000", SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneSourceFillColor", nil, [NSBundle mainBundle], @"Color of source pane fill when moving/swapping a split pane.\nShould be a web-style color, #rrggbb. You can also use p3#rrggbb for p3 color space.", @"Advanced setting: splitPaneSourceFillColor"))
DEFINE_STRING(splitPaneSourceBorderColor, @"#ffffff", SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneSourceBorderColor", nil, [NSBundle mainBundle], @"Color of source pane outer border when moving/swapping a split pane.\nShould be a web-style color, #rrggbb. You can also use p3#rrggbb for p3 color space.", @"Advanced setting: splitPaneSourceBorderColor"))
DEFINE_STRING(splitPaneSourceInnerBorderColor, @"#000000", SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneSourceInnerBorderColor", nil, [NSBundle mainBundle], @"Color of source pane inner border when moving/swapping a split pane.\nShould be a web-style color, #rrggbb. You can also use p3#rrggbb for p3 color space.", @"Advanced setting: splitPaneSourceInnerBorderColor"))
DEFINE_STRING(splitPaneTargetDropFillColor, @"#800000", SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneTargetDropFillColor", nil, [NSBundle mainBundle], @"Color of drop target fill when dragging a split pane.\nShould be a web-style color, #rrggbb. You can also use p3#rrggbb for p3 color space.", @"Advanced setting: splitPaneTargetDropFillColor"))
DEFINE_STRING(splitPaneTargetDropBorderColor, @"#ffffff", SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneTargetDropBorderColor", nil, [NSBundle mainBundle], @"Color of drop target outer border when dragging a split pane.\nShould be a web-style color, #rrggbb. You can also use p3#rrggbb for p3 color space.", @"Advanced setting: splitPaneTargetDropBorderColor"))
DEFINE_STRING(splitPaneTargetDropInnerBorderColor, @"#000000", SECTION_TABS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneTargetDropInnerBorderColor", nil, [NSBundle mainBundle], @"Color of drop target inner border when dragging a split pane.\nShould be a web-style color, #rrggbb. You can also use p3#rrggbb for p3 color space.", @"Advanced setting: splitPaneTargetDropInnerBorderColor"))

#pragma mark Mouse

#define SECTION_MOUSE @"Mouse"
DEFINE_STRING(alternateMouseScrollStringForUp, @"", SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alternateMouseScrollStringForUp", nil, [NSBundle mainBundle], @"Scroll wheel up sends the specified text when in alternate screen mode.\n"
              @"The value should use Vim syntax, such as \\e for escape.", @"Advanced setting: alternateMouseScrollStringForUp"));
DEFINE_STRING(alternateMouseScrollStringForDown, @"", SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alternateMouseScrollStringForDown", nil, [NSBundle mainBundle], @"Scroll wheel down sends the specified text when in alternate screen mode.\n"
              @"The value should use Vim syntax, such as \\e for escape.", @"Advanced setting: alternateMouseScrollStringForDown"));
DEFINE_SETTABLE_BOOL(alternateMouseScroll, AlternateMouseScroll, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alternateMouseScroll", nil, [NSBundle mainBundle], @"Scroll wheel sends arrow keys when in alternate screen mode.", @"Advanced setting: alternateMouseScroll"));
DEFINE_BOOL(pinchToChangeFontSizeDisabled, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pinchToChangeFontSizeDisabled", nil, [NSBundle mainBundle], @"Disable changing font size in response to a pinch gesture.", @"Advanced setting: pinchToChangeFontSizeDisabled"));
DEFINE_BOOL(useSystemCursorWhenPossible, UseSystemCursorWhenPossibleDefault(), SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useSystemCursorWhenPossible", nil, [NSBundle mainBundle], @"Use system cursor icons when possible.", @"Advanced setting: useSystemCursorWhenPossible"));
DEFINE_BOOL(alwaysAcceptFirstMouse, YES, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alwaysAcceptFirstMouse", nil, [NSBundle mainBundle], @"Always accept first mouse event on terminal windows.\nThis means clicks will work the same when iTerm2 is active as when it’s inactive. Note that there is a separate setting for mouse reporting on first mouse.", @"Advanced setting: alwaysAcceptFirstMouse"));
DEFINE_BOOL(autodetectMouseReportingStuck, YES, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.autodetectMouseReportingStuck", nil, [NSBundle mainBundle], @"Automatically detect when mouse reporting got stuck on?\nThis watches for parts of mouse reporting control sequences being printed to the screen", @"Advanced setting: autodetectMouseReportingStuck"));
DEFINE_BOOL(reportOnFirstMouse, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.reportOnFirstMouse", nil, [NSBundle mainBundle], @"Send mouse reports when you click in a window that isn't already frontmouse?", @"Advanced setting: reportOnFirstMouse"));
DEFINE_BOOL(doubleReportScrollWheel, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.doubleReportScrollWheel", nil, [NSBundle mainBundle], @"Double-report scroll wheel events to work around tmux scrolling bug.", @"Advanced setting: doubleReportScrollWheel"));
DEFINE_BOOL(stealKeyFocus, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.stealKeyFocus", nil, [NSBundle mainBundle], @"When Focus Follows Mouse is enabled, steal key focus even when inactive.", @"Advanced setting: stealKeyFocus"));
DEFINE_BOOL(aggressiveFocusFollowsMouse, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aggressiveFocusFollowsMouse", nil, [NSBundle mainBundle], @"When Focus Follows Mouse is enabled, activate the window under the cursor when iTerm2 becomes active?", @"Advanced setting: aggressiveFocusFollowsMouse"));
DEFINE_BOOL(cmdClickWhenInactiveInvokesSemanticHistory, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.cmdClickWhenInactiveInvokesSemanticHistory", nil, [NSBundle mainBundle], @"⌘-click in an active pane while iTerm2 isn't the active app invokes Semantic History.\nBy default, iTerm2 respects the OS standard that ⌘-click in an app that doesn't have keyboard focus behaves like a non-⌘ click that does not raise the window.", @"Advanced setting: cmdClickWhenInactiveInvokesSemanticHistory"));
DEFINE_BOOL(enableUnderlineSemanticHistoryOnCmdHover, YES, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.enableUnderlineSemanticHistoryOnCmdHover", nil, [NSBundle mainBundle], @"Underline Semantic History-selectable items under the cursor while holding ⌘?", @"Advanced setting: enableUnderlineSemanticHistoryOnCmdHover"));
DEFINE_BOOL(enableCmdClickPromptForShowCommandInfo, YES, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.enableCmdClickPromptForShowCommandInfo", nil, [NSBundle mainBundle], @"⌘-click in the prompt shows the Command Info window", @"Advanced setting: enableCmdClickPromptForShowCommandInfo"));
DEFINE_BOOL(sensitiveScrollWheel, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sensitiveScrollWheel", nil, [NSBundle mainBundle], @"Scroll on any scroll wheel movement, no matter how small?", @"Advanced setting: sensitiveScrollWheel"));
DEFINE_FLOAT(scrollWheelAcceleration, 1, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.scrollWheelAcceleration", nil, [NSBundle mainBundle], @"Speed up scroll gestures by this factor.", @"Advanced setting: scrollWheelAcceleration"));

// This defines the fraction of a character's width on its right side that is used to
// select the NEXT character.
//        |   A rightward drag beginning left of the bar selects G.
//        <-> [iTermAdvancedSettingsModel fractionOfCharacterSelectingNextNeighbor] * charWidth
//  <-------> Character width
//   .-----.  .      :
//  ;         :      :
//  :         :      :
//  :    ---- :------:
//  '       : :      :
//   `-----'  :      :
DEFINE_FLOAT(fractionOfCharacterSelectingNextNeighbor, 0.35, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fractionOfCharacterSelectingNextNeighbor", nil, [NSBundle mainBundle], @"Fraction of character’s width on its right side that can be used to select the character to its right.", @"Advanced setting: fractionOfCharacterSelectingNextNeighbor"));
DEFINE_BOOL(naturalScrollingAffectsHorizontalMouseReporting, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.naturalScrollingAffectsHorizontalMouseReporting", nil, [NSBundle mainBundle], @"Horizontal scrolling is reversed when “Natural scrolling” is enabled in System Settings", @"Advanced setting: naturalScrollingAffectsHorizontalMouseReporting"));
DEFINE_FLOAT(horizontalScrollingSensitivity, 0.1, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.horizontalScrollingSensitivity", nil, [NSBundle mainBundle], @"Sensitivity of mouse wheel for horizontal scrolling.\nUse 0 to disable. Value should be between 0 and 1. Changes to this setting only affect new sessions.", @"Advanced setting: horizontalScrollingSensitivity"));
DEFINE_BOOL(useDoubleClickDelayForCommandSelection, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useDoubleClickDelayForCommandSelection", nil, [NSBundle mainBundle], @"Wait to be sure it's not a double click before selecting a command", @"Advanced setting: useDoubleClickDelayForCommandSelection"));
DEFINE_BOOL(requireOptionToDragSplitPaneTitleBar, NO, SECTION_MOUSE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.requireOptionToDragSplitPaneTitleBar", nil, [NSBundle mainBundle], @"Require Option to be pressed to drag a split pane by its title bar?\nThis helps prevent accidental drags.", @"Advanced setting: requireOptionToDragSplitPaneTitleBar"));

#pragma mark Terminal

#define SECTION_TERMINAL @"Terminal"

DEFINE_BOOL(bounceOnInactiveBell, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.bounceOnInactiveBell", nil, [NSBundle mainBundle], @"Bounce dock icon when the bell rings while another app is active?", @"Advanced setting: bounceOnInactiveBell"));
DEFINE_BOOL(traditionalVisualBell, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.traditionalVisualBell", nil, [NSBundle mainBundle], @"Visual bell flashes the whole screen, not just a bell icon.", @"Advanced setting: traditionalVisualBell"));
DEFINE_FLOAT(indicatorFlashInitialAlpha, 0.5, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.indicatorFlashInitialAlpha", nil, [NSBundle mainBundle], @"Initial alpha value when flashing the visual bell or search wraparound indicator", @"Advanced setting: indicatorFlashInitialAlpha"));
DEFINE_FLOAT(timeBetweenBlinks, 0.5, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.timeBetweenBlinks", nil, [NSBundle mainBundle], @"Cursor blink speed (seconds).", @"Advanced setting: timeBetweenBlinks"));
DEFINE_BOOL(doNotSetCtype, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.doNotSetCtype", nil, [NSBundle mainBundle], @"Never set the CTYPE environment variable.", @"Advanced setting: doNotSetCtype"));
DEFINE_BOOL(debugShowPromptMarkRangesInLegacyRenderer, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.debugShowPromptMarkRangesInLegacyRenderer.WithPath", nil, [NSBundle mainBundle], @"Debug: highlight prompt mark prompt/command/excluded ranges in the legacy (non-GPU) renderer.\nWhen enabled, the legacy renderer overlays a blue outline around each visible prompt mark’s prompt range (OSC 133 A to B), a green outline around its command range (B to C), and a red outline around each excluded subrange (PS2 prefixes and right-prompt regions recorded via OSC 133 k=). Turn off “%@” to see this. Intended for development and bug reports; leave off in normal use.", @"Advanced setting: debugShowPromptMarkRangesInLegacyRenderer. The description is shown with the path in place of %@ (iTermSettingsPathReference): %@ is the path to a setting in Settings, such as “Settings › General › Performance › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."));
// For these, 1 is more aggressive and 0 turns the feature off:
DEFINE_FLOAT(smartCursorColorBgThreshold, 0.5, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.smartCursorColorBgThreshold", nil, [NSBundle mainBundle], @"Threshold for Smart Cursor Color for background color (0 to 1).\n0 means the cursor’s background color will always be the cell’s text color, while 1 means it will always be black or white.", @"Advanced setting: smartCursorColorBgThreshold"));
DEFINE_FLOAT(smartCursorColorFgThreshold, 0.75, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.smartCursorColorFgThreshold", nil, [NSBundle mainBundle], @"Threshold for Smart Cursor Color for text color (0 to 1).\n0 means the cursor’s text color will always be the cell’s background color, while 1 means it will always be black or white.", @"Advanced setting: smartCursorColorFgThreshold"));
DEFINE_STRING(findUrlsRegex,
              @"https?://([a-z0-9A-Z]+(:[a-zA-Z0-9]+)?@)?[a-z0-9A-Z\\-]+(\\.[a-z0-9A-Z\\-]+)*"
              @"((:[0-9]+)?)(/[a-zA-Z0-9;:/\\.\\-_+%~?&amp;@=#\\(\\)]*)?", SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.findUrlsRegex", nil, [NSBundle mainBundle], @"Regular expression for “Find URLs” command.", @"Advanced setting: findUrlsRegex"));
DEFINE_BOOL(findURLsRespectsSoftBoundaries, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.findURLsRespectsSoftBoundaries", nil, [NSBundle mainBundle], @"When using “Find URLs”, extend results across soft boundaries like tmux pane dividers.", @"Advanced setting: findURLsRespectsSoftBoundaries"));
DEFINE_SETTABLE_FLOAT(echoProbeDuration, EchoProbeDuration, 0.5, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.echoProbeDuration", nil, [NSBundle mainBundle], @"Amount of time to wait while testing if echo is on (seconds).\nThis is used by the password manager to ensure you're at a password prompt. Set to 0 to disable echo probe.", @"Advanced setting: echoProbeDuration"));
DEFINE_BOOL(disablePasswordManagerAnimations, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disablePasswordManagerAnimations", nil, [NSBundle mainBundle], @"Disable animations for showing/hiding password manager.", @"Advanced setting: disablePasswordManagerAnimations"));
DEFINE_SETTABLE_BOOL(noSyncSilenceAnnoyingBellAutomatically, NoSyncSilenceAnnoyingBellAutomatically, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSilenceAnnoyingBellAutomatically", nil, [NSBundle mainBundle], @"Automatically silence bell when it rings too much.", @"Advanced setting: noSyncSilenceAnnoyingBellAutomatically"));
DEFINE_SETTABLE_STRING(noSyncVariablesToReport, NoSyncVariablesToReport, @"", SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncVariablesToReport", nil, [NSBundle mainBundle], @"Variables to report via control sequence\nThis is a comma-delimited list of variables that can be reported with the OSC 1337 ReportVariable=name control sequence. Each variable name must be prefixed with “allow:” or “deny:”.", @"Advanced setting: noSyncVariablesToReport"));
DEFINE_BOOL(restoreWindowContents, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.restoreWindowContents", nil, [NSBundle mainBundle], @"Restore window contents at startup.\nThis requires “System Settings > Desktop & Dock > Close windows when quitting an app” to be off.", @"Advanced setting: restoreWindowContents"));
DEFINE_INT(numberOfLinesForAccessibility, 1000, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.numberOfLinesForAccessibility", nil, [NSBundle mainBundle], @"Maximum number of lines of history to expose to Accessibility.\nAccessibility APIs can make iTerm2 slow. In order to limit the effect, you can restrict the number of lines in each session that are visible to accessibility. The last lines of each session will be made accessible.", @"Advanced setting: numberOfLinesForAccessibility"));
DEFINE_INT(triggerRadius, 3, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.triggerRadius", nil, [NSBundle mainBundle], @"Number of screen lines to match against trigger regular expressions.\nTrigger regular expressions are matched against the last logical line of text when a newline is received. A search is performed to find the start of the line. Since very long lines would cause performance problems, the search (and consequently the regular expression match, highlighting, and so on) is limited to this many screen lines.", @"Advanced setting: triggerRadius"));
DEFINE_BOOL(allowIdempotentTriggers, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowIdempotentTriggers", nil, [NSBundle mainBundle], @"Evaluate idempotent triggers periodically in interactive apps, even when triggers in interactive apps are disabled.", @"Advanced setting: allowIdempotentTriggers"));
DEFINE_FLOAT(idempotentTriggerModeRateLimit, 0.25, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.idempotentTriggerModeRateLimit", nil, [NSBundle mainBundle], @"When evaluating idempotent triggers in interactive apps, wait this long (in seconds) between updates.\nThis limits the performance impact of trigger evaluation.", @"Advanced setting: idempotentTriggerModeRateLimit"));
DEFINE_BOOL(requireCmdForDraggingText, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.requireCmdForDraggingText", nil, [NSBundle mainBundle], @"To drag images or selected text, you must hold ⌘. This prevents accidental drags.", @"Advanced setting: requireCmdForDraggingText"));
DEFINE_BOOL(focusReportingEnabled, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.focusReportingEnabled", nil, [NSBundle mainBundle], @"Apps may turn on Focus Reporting.\nFocus reporting causes iTerm2 to send an escape sequence when a session gains or loses focus. It can cause problems when an ssh session dies unexpectedly because it gets left on, so some users prefer to disable it.", @"Advanced setting: focusReportingEnabled"));
DEFINE_BOOL(useColorfgbgFallback, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useColorfgbgFallback", nil, [NSBundle mainBundle], @"Use fallback for COLORFGBG if no exact match found?\nThe COLORFGBG variable indicates the ANSI colors that match the foreground and background colors. If no colors match and this setting is enabled, then the variable will be set to 15;0 to indicate a dark background or 0;15 to indicate a light background.", @"Advanced setting: useColorfgbgFallback"));
DEFINE_BOOL(zeroWidthSpaceAdvancesCursor, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.zeroWidthSpaceAdvancesCursor", nil, [NSBundle mainBundle], @"Zero-Width Space (U+200B) advances cursor?\nWhile a zero-width space should not advance the cursor per the Unicode spec, both Terminal.app and Konsole do this, and Weechat depends on it. You must restart iTerm2 after changing this setting.", @"Advanced setting: zeroWidthSpaceAdvancesCursor"));
DEFINE_BOOL(stripZeroWidthFormatCharactersOnPaste, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.stripZeroWidthFormatCharactersOnPaste", nil, [NSBundle mainBundle], @"Strip zero-width bidi/format characters when pasting?\nCharacters like the Zero-Width Non-Joiner (U+200C, the Persian half-space), ZWJ, LRM, and RLM are invisible but macOS classifies them as control characters, so line editors like zsh render them as a visible <200c> at the prompt. Turn this on to remove them from pasted text so the command line stays clean. Off by default because these characters are meaningful; enabling this changes the pasted text.", @"Advanced setting: stripZeroWidthFormatCharactersOnPaste"));
DEFINE_BOOL(fullHeightCursor, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fullHeightCursor", nil, [NSBundle mainBundle], @"Cursor occupies line spacing area.\nIf lines have more than 100% vertical spacing and this setting is enabled the bottom of the cursor will be aligned to the bottom of the spacing area.", @"Advanced setting: fullHeightCursor"));
DEFINE_FLOAT(underlineCursorOffset, 0, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.underlineCursorOffset", nil, [NSBundle mainBundle], @"Vertical offset for underline cursor.\nPositive values move it up, negative values move it down.", @"Advanced setting: underlineCursorOffset"));
DEFINE_SETTABLE_OPTIONAL_BOOL(preventEscapeSequenceFromClearingHistory, PreventEscapeSequenceFromClearingHistory, nil, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.preventEscapeSequenceFromClearingHistory", nil, [NSBundle mainBundle], @"Prevent CSI 3 J from clearing scrollback history?\nThis is also known as the terminfo E3 capability.", @"Advanced setting: preventEscapeSequenceFromClearingHistory"));
DEFINE_SETTABLE_OPTIONAL_BOOL(preventEscapeSequenceFromChangingProfile, PreventEscapeSequenceFromChangingProfile, nil, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.preventEscapeSequenceFromChangingProfile", nil, [NSBundle mainBundle], @"Prevent control sequences from changing the current profile?", @"Advanced setting: preventEscapeSequenceFromChangingProfile"));
DEFINE_SETTABLE_BOOL(warnAboutSecureKeyboardInputWithOpenCommand, WarnAboutSecureKeyboardInputWithOpenCommand, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.warnAboutSecureKeyboardInputWithOpenCommand", nil, [NSBundle mainBundle], @"Warn if the `open` command appears to fail when secure keyboard input is enabled?", @"Advanced setting: warnAboutSecureKeyboardInputWithOpenCommand"))
DEFINE_INT(maxHistoryLinesToRestore, 20000, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.maxHistoryLinesToRestore", nil, [NSBundle mainBundle], @"Maximum number of lines of history to restore.\nWhen the app is relaunched, only the last N lines of history are restored to avoid making launch too slow. If you reduce this number, existing sessions won't be affected until their history is cleared.", @"Advanced setting: maxHistoryLinesToRestore"));

DEFINE_FLOAT(verticalBarCursorWidth, 1, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.verticalBarCursorWidth", nil, [NSBundle mainBundle], @"Width of vertical bar cursor.", @"Advanced setting: verticalBarCursorWidth"));
DEFINE_SETTABLE_BOOL(acceptOSC7, AcceptOSC7, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.acceptOSC7", nil, [NSBundle mainBundle], @"Accept OSC 7 to set username, hostname, and path. iTerm2 shell integration now reports this information using OSC 7, so turning this off also disables shell integration’s username, hostname, and directory tracking.", @"Advanced setting: acceptOSC7"));
DEFINE_BOOL(detectPasswordInput, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.detectPasswordInput", nil, [NSBundle mainBundle], @"Show key at cursor at password prompt?", @"Advanced setting: detectPasswordInput"));
DEFINE_FLOAT(detectPasswordInputDebounce, 0.2, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.detectPasswordInputDebounce", nil, [NSBundle mainBundle], @"How long (seconds) terminal echo must remain disabled before iTerm2 treats it as a password prompt.\nThis prevents shell scripts that briefly turn off echo (e.g. while reading the response to an OSC report request) from triggering the password manager. Set to 0 to disable debouncing.", @"Advanced setting: detectPasswordInputDebounce"));
DEFINE_BOOL(tabsWrapAround, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tabsWrapAround", nil, [NSBundle mainBundle], @"Tabs wrap around to the next line.\nThis is useful for preserving tabs for later copying to the pasteboard. It breaks backward compatibility and may cause layout problems with programs that don’t expect this behavior.", @"Advanced setting: tabsWrapAround"));
DEFINE_STRING(sshSchemePath, @"ssh", SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sshSchemePath", nil, [NSBundle mainBundle], @"Command to run when handling an ssh:// URL.", @"Advanced setting: sshSchemePath"));
DEFINE_INT(defaultTabStopWidth, 8, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.defaultTabStopWidth", nil, [NSBundle mainBundle], @"Default tab stop width for new sessions.\nNote: this will break drawing in emacs and other apps.", @"Advanced setting: defaultTabStopWidth"));
DEFINE_BOOL(convertItalicsToReverseVideoForTmux, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.convertItalicsToReverseVideoForTmux", nil, [NSBundle mainBundle], @"Convert italics to reverse video in tmux integration?\nThis is effective when the default TERM reported by tmux matches *screen*.", @"Advanced setting: convertItalicsToReverseVideoForTmux"));
DEFINE_BOOL(convertItalicsToReverseVideoForTmuxBugwardsCompatible, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.convertItalicsToReverseVideoForTmuxBugwardsCompatible", nil, [NSBundle mainBundle], @"Convert italics to reverse video in tmux integration, even when TERM matches *tmux*?\nThis was the default behavior for a long time, but it was incorrect. The conversion should only be done when TERM matches *screen*.", @"Advanced setting: convertItalicsToReverseVideoForTmuxBugwardsCompatible"));
DEFINE_FLOAT(bellRateLimit, 0.1, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.bellRateLimit", nil, [NSBundle mainBundle], @"Minimum time between beeping or flashing screen on bell, in seconds.\nIf the time interval between bells is less than this amount of time, it will be ignored.", @"Advanced setting: bellRateLimit"));
DEFINE_FLOAT(progressReportTimeout, 15, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.progressReportTimeout", nil, [NSBundle mainBundle], @"Hide a progress bar reported with OSC 9;4 after this many seconds without an update.\nA program that exits without clearing its progress bar would otherwise leave it showing. Set to 0 to keep it until the program clears it.", @"Advanced setting: progressReportTimeout"));
DEFINE_BOOL(translateScreenToXterm, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.translateScreenToXterm", nil, [NSBundle mainBundle], @"Support TERM=screen\nMost notably, this fixes italics replacing inverse text.", @"Advanced setting: translateScreenToXterm"));
DEFINE_BOOL(shouldSetTerminfoDirs, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.shouldSetTerminfoDirs", nil, [NSBundle mainBundle], @"Set $TERMINFO_DIRS to add modern terminal features to xterm-like $TERMs?\niTerm2 ships with extended terminfo capabilities for common TERMs (xterm, xterm-new, and xterm-256color). For example, it enables undercurl. New sessions get created with a TERMINFO_DIRS that make the customized TERMINFOs take precedence over the system defaults.", @"Advanced setting: shouldSetTerminfoDirs"));

// See the discussion in -[VT100Output reportSecondaryDeviceAttribute]
DEFINE_INT(xtermVersion, 2500, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.xtermVersion", nil, [NSBundle mainBundle], @"xterm version for secondary device attributes (SDA).\nIncreasing this number enables more features in apps but may break things. Use 95 to recover pre-3.4.10 behavior.", @"Advanced setting: xtermVersion"));
DEFINE_BOOL(p3, YES, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.p3", nil, [NSBundle mainBundle], @"Use P3 as default color space? If No, sRGB will be used.", @"Advanced setting: p3"));
DEFINE_STRING(fileDropCoprocess, @"", SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fileDropCoprocess", nil, [NSBundle mainBundle], @"When files are dropped into a terminal window, execute a silent coprocess.\nThis is an interpolated string. Use \\(filenames) to reference the shell-quoted, space-delimited full paths to the dropped files. If this preference is empty, the filenames get pasted instead.", @"Advanced setting: fileDropCoprocess"))
DEFINE_INT(maxURLLength, 2097152, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.maxURLLength", nil, [NSBundle mainBundle], @"Maximum length for OSC 8 URLs", @"Advanced setting: maxURLLength"));
DEFINE_BOOL(defaultWideMode, NO, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.defaultWideMode", nil, [NSBundle mainBundle], @"When rendering natively, use wide mode by default?", @"Advanced setting: defaultWideMode"));

#if ITERM2_SHARED_ARC

DEFINE_SECURE_BOOL(enableSecureKeyboardEntryAutomatically, EnableSecureKeyboardEntryAutomatically, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.enableSecureKeyboardEntryAutomatically", nil, [NSBundle mainBundle], @"Automatically enable secure keyboard entry at password prompts?", @"Advanced setting: enableSecureKeyboardEntryAutomatically"));
#endif  // ITERM2_SHARED_ARC

DEFINE_INT(bufferDepth, 40, SECTION_TERMINAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.bufferDepth", nil, [NSBundle mainBundle], @"Maximum number of chunks to buffer.\nIn general, these chunks are 1024 bytes. A larger value increases buffer bloat but—up to a limit—can improve performance in the fast path of ASCII text.", @"Advanced setting: bufferDepth"));

#pragma mark Hotkey

#define SECTION_HOTKEY @"Hotkey"
DEFINE_FLOAT(hotkeyTermAnimationDuration, 0.25, SECTION_HOTKEY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.hotkeyTermAnimationDuration", nil, [NSBundle mainBundle], @"Duration in seconds of the hotkey window animation.\nWarning: reducing this value may cause problems if you have multiple displays.", @"Advanced setting: hotkeyTermAnimationDuration"));
DEFINE_FLOAT(openQuicklyAnimationDuration, 0.12, SECTION_HOTKEY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openQuicklyAnimationDuration", nil, [NSBundle mainBundle], @"Duration in seconds of the Open Quickly window height animation.\nSet to 0 to disable the animation.", @"Advanced setting: openQuicklyAnimationDuration"));
DEFINE_BOOL(dockIconTogglesWindow, NO, SECTION_HOTKEY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.dockIconTogglesWindow", nil, [NSBundle mainBundle], @"If the only window is a hotkey window, then clicking the dock icon shows or hides it.", @"Advanced setting: dockIconTogglesWindow"));
DEFINE_BOOL(hotkeyWindowFloatsAboveOtherWindows, NO, SECTION_HOTKEY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.hotkeyWindowFloatsAboveOtherWindows.WithPath", nil, [NSBundle mainBundle], @"The hotkey window floats above other windows even when another application is active.\nThis setting is only effective when “%@” is on.", @"Advanced setting: hotkeyWindowFloatsAboveOtherWindows. The description is shown with the path in place of %@ (iTermSettingsPathReference): %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."));
DEFINE_FLOAT(hotKeyDoubleTapMaxDelay, 0.3, SECTION_HOTKEY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.hotKeyDoubleTapMaxDelay", nil, [NSBundle mainBundle], @"The maximum amount of time allowed between presses of a modifier key when performing a modifier double-tap.", @"Advanced setting: hotKeyDoubleTapMaxDelay"));
DEFINE_FLOAT(hotKeyDoubleTapMinDelay, 0.01, SECTION_HOTKEY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.hotKeyDoubleTapMinDelay", nil, [NSBundle mainBundle], @"The minimum amount of time required between presses of a modifier key when performing a modifier double-tap.", @"Advanced setting: hotKeyDoubleTapMinDelay"));
DEFINE_BOOL(showPinnedIndicator, NO, SECTION_HOTKEY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showPinnedIndicator", nil, [NSBundle mainBundle], @"Show indicator for pinned hotkey windows.", @"Advanced setting: showPinnedIndicator"));

#pragma mark General

#define SECTION_GENERAL @"General"

DEFINE_SETTABLE_STRING(searchCommand, SearchCommand, @"https://google.com/search?q=%@", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.searchCommand", nil, [NSBundle mainBundle], @"Template for URL of search engine.\niTerm2 replaces the string “%@” with the text to search for. Query parameter percent escaping is used.", @"Advanced setting: searchCommand"));
DEFINE_SETTABLE_STRING(searchSuggestURL, SearchSuggestURL, @"https://suggestqueries.google.com/complete/search?client=firefox&q=%@", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.searchSuggestURL", nil, [NSBundle mainBundle], @"Template of URL for typeahead search suggestions.\niTerm replaces the string “%@” with the text to search for. Query parameter percent escaping is used.", @"Advanced setting: searchSuggestURL"));
DEFINE_INT(autocompleteMaxOptions, 20, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.autocompleteMaxOptions", nil, [NSBundle mainBundle], @"Number of autocomplete options to present.\nA value less than 100 is recommended.", @"Advanced setting: autocompleteMaxOptions"));
DEFINE_FLOAT(minRunningTime, 10, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minRunningTime", nil, [NSBundle mainBundle], @"Grace period for automatic quitting after the last window is closed.\nIf iTerm2 is configured to quit automatically when the last window is closed, this setting gives a grace period (in seconds) after startup where that feature is disabled. Set to 0 to have no grace period.", @"Advanced setting: minRunningTime"));
DEFINE_FLOAT(updateScreenParamsDelay, 1, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.updateScreenParamsDelay", nil, [NSBundle mainBundle], @"Delay after changing number of screens/resolution until refresh (seconds).\nThis works around OS bugs where it takes some time after a screen change before it is safe to resize windows.", @"Advanced setting: updateScreenParamsDelay"));
DEFINE_BOOL(disableAppNap, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableAppNap", nil, [NSBundle mainBundle], @"Disable App Nap.\nChange effective after restarting iTerm2.", @"Advanced setting: disableAppNap"));
DEFINE_BOOL(preventSleepOnBatteryToo, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.preventSleepOnBatteryToo", nil, [NSBundle mainBundle], @"Prevent system idle sleep on battery too, for profiles with “Prevent sleep” enabled?\nBy default the “Prevent sleep” profile setting only prevents idle sleep while connected to power. Enable this to also prevent idle sleep on battery.", @"Advanced setting: preventSleepOnBatteryToo"));
DEFINE_FLOAT(idleTimeSeconds, 2, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.idleTimeSeconds", nil, [NSBundle mainBundle], @"Time in seconds before a session is considered idle.\nUsed for updating icons and activity indicator in tabs.", @"Advanced setting: idleTimeSeconds"));
DEFINE_FLOAT(findDelaySeconds, 1, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.findDelaySeconds", nil, [NSBundle mainBundle], @"Time to wait before performing Find action on 1- or 2- character queries.", @"Advanced setting: findDelaySeconds"));
DEFINE_INT(maximumBytesToProvideToServices, 100000, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.maximumBytesToProvideToServices", nil, [NSBundle mainBundle], @"Maximum number of bytes of selection to provide to Services.\nA large value here can cause performance issues when you have a big selection.", @"Advanced setting: maximumBytesToProvideToServices"));
DEFINE_INT(maximumBytesToProvideToPythonAPI, 100, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.maximumBytesToProvideToPythonAPI", nil, [NSBundle mainBundle], @"Maximum number of bytes of selection to provide to Python API.\nA large value here can cause performance issues when you have a big selection.", @"Advanced setting: maximumBytesToProvideToPythonAPI"));
DEFINE_BOOL(useOpenDirectory, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useOpenDirectory", nil, [NSBundle mainBundle], @"Use Open Directory to determine the user shell", @"Advanced setting: useOpenDirectory"));
DEFINE_SETTABLE_BOOL(disableDECRQCRA, DisableDECRQCRA, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableDECRQCRA", nil, [NSBundle mainBundle], @"Disable DECRQCRA?\nThis control sequence allows an app running in the terminal to read its contents.", @"Advanced setting: disableDECRQCRA"));
DEFINE_BOOL(disablePotentiallyInsecureEscapeSequences, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disablePotentiallyInsecureEscapeSequences", nil, [NSBundle mainBundle], @"Disable potentially insecure escape sequences.\nSome features of iTerm2 expand the surface area for security issues. Consider turning this on when viewing untrusted content. The following custom escape sequences will be disabled: RemoteHost, StealFocus, CurrentDir, SetProfile, CopyToClipboard, EndCopy, File, SetBackgroundImageFile, ReportWindowFrame, ReportScreenFrames, it2ssh, SendConductor, OSC 134, OSC 7577, OSC 6’s proxy icon-changing feature. The following DEC sequences are disabled: DECRQCRA. The following xterm extensions are disabled: Window Title Reporting, Icon Title Reporting, Window Position Reporting, Window Size Reporting. This will break displaying inline images, file download, some shell integration features, and other features. SSH integration (it2ssh) is also turned off.", @"Advanced setting: disablePotentiallyInsecureEscapeSequences"));
DEFINE_BOOL(performDictionaryLookupOnQuickLook, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.performDictionaryLookupOnQuickLook", nil, [NSBundle mainBundle], @"Perform dictionary lookups on force press.\nIf this is NO, force press will still preview the Semantic History action; only dictionary lookups can be disabled.", @"Advanced setting: performDictionaryLookupOnQuickLook"));
DEFINE_STRING(webUserAgent, @"Mozilla/5.0 (Macintosh; Intel Mac OS X 14_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Safari/605.1.15", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.webUserAgent", nil, [NSBundle mainBundle], @"User agent for web views. Leave empty to use system default.", @"Advanced setting: webUserAgent"));

DEFINE_BOOL(jiggleTTYSizeOnClearBuffer, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.jiggleTTYSizeOnClearBuffer", nil, [NSBundle mainBundle], @"Redraw the screen after the Clear Buffer menu item is selected.\nWhen enabled, the TTY size is briefly changed after clearing the buffer to cause the shell or current app to redraw.", @"Advanced setting: jiggleTTYSizeOnClearBuffer"));
DEFINE_BOOL(saveScrollBufferWhenClearing, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.saveScrollBufferWhenClearing", nil, [NSBundle mainBundle], @"Save scroll buffer when clearing screen.\nWhen enabled, saves the current screen into scroll back buffer instead of clearing it.", @"Advanced setting: saveScrollBufferWhenClearing"));
DEFINE_BOOL(saveScrollbackWhenCursorMovesAbovePrompt, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.saveScrollbackWhenCursorMovesAbovePrompt", nil, [NSBundle mainBundle], @"Save the screen to scrollback when an app moves the cursor above the prompt.\nSome full-screen programs that don’t use the alternate screen buffer repaint by moving the cursor to the top of the screen and overwriting whatever was already there, destroying content you can still see. When enabled, iTerm2 first scrolls the visible screen into history so that content isn’t lost. Requires shell integration.", @"Advanced setting: saveScrollbackWhenCursorMovesAbovePrompt"));
DEFINE_BOOL(indicateBellsInDockBadgeLabel, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.indicateBellsInDockBadgeLabel", nil, [NSBundle mainBundle], @"Indicate the number of bells rung while the app is inactive in the dock icon’s badge label", @"Advanced setting: indicateBellsInDockBadgeLabel"));
DEFINE_BOOL(showSuiteNameInDockIcon, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showSuiteNameInDockIcon", nil, [NSBundle mainBundle], @"Overlay the suite name on the dock icon when launched with -suite.\nWhen you run an isolated instance with the -suite argument, its name is drawn across the lower third of the dock icon so you can tell instances apart.", @"Advanced setting: showSuiteNameInDockIcon"));
DEFINE_STRING(downloadsDirectory, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.downloadsDirectory", nil, [NSBundle mainBundle], @"Downloads folder.\nIf set, downloaded files go to this location instead of the user’s $HOME/Downloads folder.", @"Advanced setting: downloadsDirectory"));
DEFINE_BOOL(noSyncSuppressDownloadConfirmation, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressDownloadConfirmation", nil, [NSBundle mainBundle], @"Suppress confirmation of terminal-initiated downloads?", @"Advanced setting: noSyncSuppressDownloadConfirmation"));
DEFINE_STRING(viewManPageCommand, @"man %@ || sleep 3", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.viewManPageCommand", nil, [NSBundle mainBundle], @"Command to view man pages.\nUsed when you press the man page button on the touch bar. %@ is replaced with the command. End the command with & to avoid opening an iTerm2 window (e.g., if you're launching an external viewer).", @"Advanced setting: viewManPageCommand"));
DEFINE_BOOL(hideStuckTooltips, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.hideStuckTooltips", nil, [NSBundle mainBundle], @"Hide stuck tooltips.\nWhen you hide iTerm2 using a hotkey while a tooltip is fading out it gets stuck because of an OS bug. Work around it with a nasty hack by enabling this feature.", @"Advanced setting: hideStuckTooltips"))
DEFINE_BOOL(openFileOverridesSendText, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openFileOverridesSendText", nil, [NSBundle mainBundle], @"Should opening a script with iTerm2 disable the default profile's “Send Text at Start” setting?\nIf you use “open iTerm2 file.command” or drag a script onto iTerm2's icon and this setting is enabled then the script will be executed in lieu of the profile's “Send Text at Start” setting. If this setting is off then both will be executed.", @"Advanced setting: openFileOverridesSendText"));
DEFINE_BOOL(statusBarIcon, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.statusBarIcon", nil, [NSBundle mainBundle], @"Add status bar icon when excluded from dock?\nWhen you turn on “Exclude from Dock and ⌘-Tab Application Switcher” a status bar icon is added to the menu bar so you can switch the setting back off. Disable this to remove the status bar icon. Doing so makes it very hard to get to Settings. You must restart iTerm2 after changing this setting.", @"Advanced setting: statusBarIcon"));
DEFINE_BOOL(menuBarItemDrawsBadge, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.menuBarItemDrawsBadge", nil, [NSBundle mainBundle], @"Draw the menu bar item text as a badge inside the icon?\nWhen enabled, a one-character result (or a number, with + for 10 or more) is drawn inside the icon instead of next to it, keeping the item square. An empty result or 0 shows the plain icon.", @"Advanced setting: menuBarItemDrawsBadge"));
DEFINE_FLOAT(statusBarHeight, 21, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.statusBarHeight", nil, [NSBundle mainBundle], @"Height of the status bar in points.\nThis will also affect the height of per-pane title bars becuase the status bar may be embedded in it. You must restart iTerm2 after changing this setting for it to take effect.", @"Advanced setting: statusBarHeight"));
DEFINE_BOOL(wrapFocus, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.wrapFocus", nil, [NSBundle mainBundle], @"Should split pane navigation by direction wrap around?", @"Advanced setting: wrapFocus"));
DEFINE_BOOL(openUntitledFile, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openUntitledFile", nil, [NSBundle mainBundle], @"Open a new window when you click the dock icon and no windows are already open, and also on app launch when no other windows are open?", @"Advanced setting: openUntitledFile"));
DEFINE_BOOL(openNewWindowAtStartup, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openNewWindowAtStartup", nil, [NSBundle mainBundle], @"Open a window at startup?\nThis is useful if you wish to use the system window restoration settings but not create a new window if none would be restored.", @"Advanced setting: openNewWindowAtStartup"));
DEFINE_FLOAT(timeToWaitForEmojiPanel, 1, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.timeToWaitForEmojiPanel", nil, [NSBundle mainBundle], @"How long to wait for the emoji panel to open in seconds?\nFloating hotkey windows adjust their level when the emoji panel is open. If it’s really slow you might need to increase this value to prevent it from appearing beneath a floating hotkey window.", @"Advanced setting: timeToWaitForEmojiPanel"));
DEFINE_FLOAT(timeoutForStringEvaluation, 10, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.timeoutForStringEvaluation", nil, [NSBundle mainBundle], @"Timeout (seconds) for evaluating RPCs.\nThis applies to invoking functions registered by scripts when using the Swift syntax for inline expressions.", @"Advanced setting: timeoutForStringEvaluation"));
DEFINE_STRING(pathToFTP, @"ftp", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pathToFTP", nil, [NSBundle mainBundle], @"Path to ftp for opening ftp: URLs.\nYou may want to set this to /usr/local/bin/ftp to use the Homebrew install.", @"Advanced setting: pathToFTP"));
DEFINE_STRING(pathToTelnet, @"telnet", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pathToTelnet", nil, [NSBundle mainBundle], @"Path to telnet for opening telnet: URLs.\nYou may want to set this to /usr/local/bin/telnet to use the Homebrew install.", @"Advanced setting: pathToTelnet"));
DEFINE_STRING(fallbackLCCType, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fallbackLCCType", nil, [NSBundle mainBundle], @"Value to set LC_CTYPE to if the machine‘s combination of country and language are not supported.\nIf unset, the encoding (e.g., UTF-8) will be used.", @"Advanced setting: fallbackLCCType"));
// See issue 6994
DEFINE_BOOL(useVirtualKeyCodesForDetectingDigits, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useVirtualKeyCodesForDetectingDigits", nil, [NSBundle mainBundle], @"Treat the top row of keys like number keys on an English keyboard for the purposes of switching panes, tabs, and windows with modifier+number.\nFor example, AZERTY requires you to hold down Shift to enter a number. To switch tabs with ⌘+Number on an AZERTY keyboard, you must enable this setting. Then, for example, ⌘-& switches to tab 1. When this setting is enabled, some user-defined shortcuts may become unavailable because the tab/window/pane switching behavior takes precedence.", @"Advanced setting: useVirtualKeyCodesForDetectingDigits"));
DEFINE_BOOL(hotkeyWindowsExcludedFromCycling, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.hotkeyWindowsExcludedFromCycling", nil, [NSBundle mainBundle], @"Hotkey windows are excluded from Cycle Through Windows.", @"Advanced setting: hotkeyWindowsExcludedFromCycling"));
DEFINE_BOOL(swapFindNextPrevious, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.swapFindNextPrevious", nil, [NSBundle mainBundle], @"Swap Find Next and Find Previous.\nIf enabled, Find Next will search up and Find Previous will search down (iTerm2's traditional behavior, which is a departure from macOS's standard). When disabled, search behaves like a normal macOS app.", @"Advanced setting: swapFindNextPrevious"));
DEFINE_BOOL(pinEditSession, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pinEditSession", nil, [NSBundle mainBundle], @"Pin Edit Session window to the session it originally edited.\nIf not set, it will affect the most recently active session.", @"Advanced setting: pinEditSession"));
DEFINE_BOOL(remapModifiersWithoutEventTap, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.remapModifiersWithoutEventTap", nil, [NSBundle mainBundle], @"Disable remapping modifiers for system shortcuts.\nThis prevents asking for accessibility permission. It breaks remapping system shortcuts like cmd-tab.", @"Advanced setting: remapModifiersWithoutEventTap"));
DEFINE_BOOL(alertsIndicateShortcuts, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alertsIndicateShortcuts", nil, [NSBundle mainBundle], @"Buttons in modal alerts indicate keyboard shortcuts.\nDo you miss Windows 95? I do.", @"Advanced setting: alertsIndicateShortcuts"));
DEFINE_BOOL(showHintsInSplitPaneMenuItems, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showHintsInSplitPaneMenuItems", nil, [NSBundle mainBundle], @"Show hints in split pane menu items to indicate horizontal vs vertical semantics.\nYou must restart iTerm2 after changing this setting for it to take effect.", @"Advanced setting: showHintsInSplitPaneMenuItems"));
DEFINE_BOOL(useOldStyleDropDownViews, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useOldStyleDropDownViews", nil, [NSBundle mainBundle], @"Use old-style find and paste progress indicator views.\nThis change will only affect new windows.", @"Advanced setting: useOldStyleDropDownViews"));
DEFINE_BOOL(synchronizeQueryWithFindPasteboard, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.synchronizeQueryWithFindPasteboard", nil, [NSBundle mainBundle], @"Synchronize search queries across windows and applications.\nNormally, when you enter a search query in a Find field all find fields in all applications get updated to hold the same value. This is utter nonsense, and can be disabled by setting this preference to No.", @"Advanced setting: synchronizeQueryWithFindPasteboard"));
DEFINE_STRING(dynamicProfilesPath, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.dynamicProfilesPath", nil, [NSBundle mainBundle], @"Path to folder with dynamic profiles.\nWhen empty, ~/Library/Application Support/iTerm2/DynamicProfiles will be used. You must restart iTerm2 after modifying this setting.", @"Advanced setting: dynamicProfilesPath"));
DEFINE_FLOAT(dynamicProfilesNotificationLatency, 0.1, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.dynamicProfilesNotificationLatency", nil, [NSBundle mainBundle], @"Delay between detecting a change to dynamic profiles and acting on it.\nIf a lot of changes happen to the DynamicProfiles folder a longer delay will help coalesce filesystem events to reduce CPU usage.", @"Advanced setting: dynamicProfilesNotificationLatency"));
DEFINE_BOOL(addDynamicTagToDynamicProfiles, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.addDynamicTagToDynamicProfiles", nil, [NSBundle mainBundle], @"Add a 'Dynamic' tag to dynamic profiles.\nWhen enabled, dynamic profiles will have a 'Dynamic' tag added to them, which can be used to filter or identify them.", @"Advanced setting: addDynamicTagToDynamicProfiles"));
DEFINE_STRING(gitSearchPath, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.gitSearchPath", nil, [NSBundle mainBundle], @"$PATH used when running git for the status bar component.\nChange this to use a custom install of git. You must restart iTerm2 for a change here to take effect.", @"Advanced setting: gitSearchPath"));
DEFINE_INT(screenshotMaxPixelHeight, 30000, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.screenshotMaxPixelHeight", nil, [NSBundle mainBundle], @"Maximum pixel height for a single screenshot file.\nScreenshots taller than this will be split into multiple files. Also affects the maximum total pixels (this value squared / 5).", @"Advanced setting: screenshotMaxPixelHeight"));
DEFINE_STRING(screenshotSaveLocation, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.screenshotSaveLocation", nil, [NSBundle mainBundle], @"Folder where the “Save” button in the screenshot window writes files.\nLeave empty to save to the Desktop. The “Save As…” button ignores this and always prompts for a location.", @"Advanced setting: screenshotSaveLocation"));
DEFINE_SETTABLE_FLOAT(gitTimeout, GitTimeout, 4, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.gitTimeout", nil, [NSBundle mainBundle], @"Timeout in seconds when running git for the status bar component.", @"Advanced setting: gitTimeout"));
DEFINE_STRING(preferredBaseDir, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.preferredBaseDir", nil, [NSBundle mainBundle], @"Folder for config files. There must not be a space in the path.\nIf empty, then ~/.config/iterm2 will be the default location.", @"Advanced setting: preferredBaseDir"));
DEFINE_INT(maximumNumberOfTriggerCommands, 16, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.maximumNumberOfTriggerCommands", nil, [NSBundle mainBundle], @"Maximum number of trigger-launched commands that can run at once.\nIf too many “Run Command…” triggers fire their commands will be queued. You must restart iTerm2 for changes to this setting to take effect.", @"Advanced setting: maximumNumberOfTriggerCommands"));
DEFINE_INT(smartSelectionRadius, 2, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.smartSelectionRadius", nil, [NSBundle mainBundle], @"Maximum number of lines before and after the click location to include in smart selection.", @"Advanced setting: smartSelectionRadius"));
DEFINE_INT(wordSelectionRegexRadius, 500, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.wordSelectionRegexRadius", nil, [NSBundle mainBundle], @"Maximum number of characters before and after the click location to search when applying word selection regex patterns.", @"Advanced setting: wordSelectionRegexRadius"));
DEFINE_FLOAT(alertTriggerRateLimit, 1, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alertTriggerRateLimit", nil, [NSBundle mainBundle], @"Rate limit for Alert triggers.\nIf the same trigger fires with less than this time interval (in seconds) between firings, it will be suppressed.", @"Advanced setting: alertTriggerRateLimit"))
DEFINE_FLOAT(userNotificationTriggerRateLimit, 0, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.userNotificationTriggerRateLimit", nil, [NSBundle mainBundle], @"Rate limit for Notification triggers.\nIf the same trigger fires with less than this time interval (in seconds) between firings, it will be suppressed.", @"Advanced setting: userNotificationTriggerRateLimit"))
DEFINE_BOOL(silentUserNotifications, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.silentUserNotifications", nil, [NSBundle mainBundle], @"System notifications should be silent.", @"Advanced setting: silentUserNotifications"));
DEFINE_BOOL(simpleNotifications, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.simpleNotifications", nil, [NSBundle mainBundle], @"Omit session identifier from notifications.\nWhen enabled, notifications will only show the message without the session name and tab number prefix.", @"Advanced setting: simpleNotifications"));

DEFINE_FLOAT(commandHistoryUsePower, 3, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.commandHistoryUsePower", nil, [NSBundle mainBundle], @"When sorting command history for auto command completion: how much should number of uses of a command contribute to its score? A higher score moves the command closer to the top of the list.\nUse 0 to ignore number of uses.", @"Advanced setting: commandHistoryUsePower"));
DEFINE_FLOAT(commandHistoryAgePower, 1, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.commandHistoryAgePower", nil, [NSBundle mainBundle], @"When sorting command history for auto command completion: how much should the time-since-last-use of a command contribute to its score? A higher score moves the command closer to the top of the list.\nUse 0 to ignore time since last use.", @"Advanced setting: commandHistoryAgePower"));
DEFINE_BOOL(performSQLiteIntegrityCheck, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.performSQLiteIntegrityCheck", nil, [NSBundle mainBundle], @"Perform restorable state integrity checks?", @"Advanced setting: performSQLiteIntegrityCheck"));
DEFINE_STRING(lastpassGroups, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.lastpassGroups", nil, [NSBundle mainBundle], @"Comma-separated list of LastPass groups for the password manager to look in for passwords.", @"Advanced setting: lastpassGroups"));
DEFINE_SETTABLE_STRING(onePasswordAccount, OnePasswordAccount, @"", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.onePasswordAccount", nil, [NSBundle mainBundle], @"1Password account name.\nThis is used if you’ve enabled the 1Password integration in the password manager. Use `op account list` to get the list of accounts. This can be an account shorthand, sign-in address, account ID, or user ID.", @"Advanced setting: onePasswordAccount"));
DEFINE_BOOL(excludeUtunFromNetworkUtilization, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.excludeUtunFromNetworkUtilization", nil, [NSBundle mainBundle], @"Exclude utun interfaces from network utilization?\nThis is useful if you use a VPN and only want to see the traffic that goes over Wi-Fi or Ethernet.", @"Advanced setting: excludeUtunFromNetworkUtilization"));
DEFINE_FLOAT(noSyncDownloadPrefsTimeout, 5.0, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncDownloadPrefsTimeout", nil, [NSBundle mainBundle], @"Timeout for downloading settings", @"Advanced setting: noSyncDownloadPrefsTimeout"));
DEFINE_BOOL(showButtonsForSelectedCommand, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showButtonsForSelectedCommand", nil, [NSBundle mainBundle], @"Show buttons at the top of a selected command?\nWhen you select a command by single clicking the command line or its output, buttons are shown on the top right with options like Copy and Share. Note that this setting only applies when marks are not “line style” such as when using Auto Composer.", @"Advanced setting: showButtonsForSelectedCommand"))
DEFINE_BOOL(enableZoomMenu, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.enableZoomMenu", nil, [NSBundle mainBundle], @"Allow the standard system menu on window Zoom buttons to open?\nmacOS has a bug that makes the app hang. Since this is a rarely used menu, it is disabled by default.", @"Advanced setting: enableZoomMenu"));
#if ITERM2_SHARED_ARC
DEFINE_SECURE_STRING(browserBundleID, BrowserBundleID, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.browserBundleID", nil, [NSBundle mainBundle], @"Bundle ID of browser to open URLs with.\nLeave empty to use system default.", @"Advanced setting: browserBundleID"));
#endif  // ITERM2_SHARED_ARC
DEFINE_FLOAT(menuTipDelay, 1.0, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.menuTipDelay", nil, [NSBundle mainBundle], @"Time to wait before showing tips in the main menu.\nSet this to a big number if you don’t like the tips.", @"Advanced setting: menuTipDelay"));

DEFINE_BOOL(revealExportedSettingsAndData, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.revealExportedSettingsAndData", nil, [NSBundle mainBundle], @"Reveal file created by “Export All Settings and Data” in finder upon completion", @"Advanced setting: revealExportedSettingsAndData"));
DEFINE_BOOL(dryRunEraseAllSettingsAndData, NO, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.dryRunEraseAllSettingsAndData", nil, [NSBundle mainBundle], @"Dry-run “Erase All Settings and Data”.\nWhen enabled, the Erase All Settings and Data button logs what it would delete (via NSLog) instead of actually deleting anything, and does not quit. Intended for testing the feature.", @"Advanced setting: dryRunEraseAllSettingsAndData"));

#pragma mark - Drawing

#define SECTION_DRAWING @"Drawing"

DEFINE_BOOL(zippyTextDrawing, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.zippyTextDrawing.WithPath", nil, [NSBundle mainBundle], @"Use zippy text drawing algorithm?\nThis draws non-ASCII text more quickly but with lower fidelity. This setting is ignored if “%@” is on.", @"Advanced setting: zippyTextDrawing. The description is shown with the path in place of %@ (iTermSettingsPathReference): %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."));
DEFINE_BOOL(lowFiCombiningMarks, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.lowFiCombiningMarks", nil, [NSBundle mainBundle], @"Prefer speed to accuracy for characters with combining marks?", @"Advanced setting: lowFiCombiningMarks"));
DEFINE_BOOL(useAdaptiveFrameRate, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useAdaptiveFrameRate", nil, [NSBundle mainBundle], @"Use adaptive framerate.\nWhen throughput is low, the screen will update at 60 frames per second. When throughput is higher, it will drop to a configurable rate (15 fps by default).", @"Advanced setting: useAdaptiveFrameRate"));
DEFINE_BOOL(disableAdaptiveFrameRateInInteractiveApps, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableAdaptiveFrameRateInInteractiveApps", nil, [NSBundle mainBundle], @"Disable adaptive framerate in interactive apps.\nTurn off adaptive frame rate while in alternate screen mode for more consistent refresh rate. This works even if alternate screen mode is disabled.", @"Advanced setting: disableAdaptiveFrameRateInInteractiveApps"));
DEFINE_FLOAT(slowFrameRate, 15.0, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.slowFrameRate", nil, [NSBundle mainBundle], @"When adaptive framerate is enabled, refresh at this rate during high throughput conditions (FPS).\n Does not apply to Metal renderer.", @"Advanced setting: slowFrameRate"));
DEFINE_FLOAT(metalSlowFrameRate, 30.0, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.metalSlowFrameRate", nil, [NSBundle mainBundle], @"When adaptive framerate is enabled and using the Metal renderer, refresh at this rate during high throughput conditions (FPS).", @"Advanced setting: metalSlowFrameRate"));
DEFINE_FLOAT(activeUpdateCadence, 60.0, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.activeUpdateCadence", nil, [NSBundle mainBundle], @"Maximum frame rate (FPS) when adaptive framerate is disabled.\nNote: this is doubled on ARM Macs for displays that support at least 120hz. Modifications to this setting will not affect existing sessions.", @"Advanced setting: activeUpdateCadence"));
DEFINE_INT(adaptiveFrameRateThroughputThreshold, 10000, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.adaptiveFrameRateThroughputThreshold", nil, [NSBundle mainBundle], @"Throughput threshold for adaptive frame rate.\nIf more than this many bytes per second are received, use the lower frame rate of 30 fps.", @"Advanced setting: adaptiveFrameRateThroughputThreshold"));
DEFINE_FLOAT(maximumFrameRate, 60.0, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.maximumFrameRate", nil, [NSBundle mainBundle], @"Frame rate (FPS) when adaptive framerate is enabled and throughput is low but not 0.", @"Advanced setting: maximumFrameRate"));
DEFINE_FLOAT(lowPowerModeFrameRate, 30.0, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.lowPowerModeFrameRate", nil, [NSBundle mainBundle], @"Maximum frame rate (FPS) when low power mode is enabled.", @"Advanced setting: lowPowerModeFrameRate"));
DEFINE_BOOL(dwcLineCache, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.dwcLineCache", nil, [NSBundle mainBundle], @"Enable cache of double-width character locations?\nThis should improve performance. It is always on in nightly builds. You must restart iTerm2 for this setting to take effect.", @"Advanced setting: dwcLineCache"));
DEFINE_BOOL(useGCDUpdateTimer, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useGCDUpdateTimer", nil, [NSBundle mainBundle], @"Use GCD-based update timer instead of NSTimer.\nThis should cause more regular screen updates. Restart iTerm2 after changing this setting.", @"Advanced setting: useGCDUpdateTimer"));
DEFINE_BOOL(drawOutlineAroundCursor, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.drawOutlineAroundCursor", nil, [NSBundle mainBundle], @"Draw outline around underline and vertical bar cursors using background color.", @"Advanced setting: drawOutlineAroundCursor"));
DEFINE_BOOL(disableCustomBoxDrawing, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableCustomBoxDrawing", nil, [NSBundle mainBundle], @"Use your typeface’s box-drawing characters instead of iTerm2’s custom drawing code.\nYou must restart iTerm2 after changing this setting.", @"Advanced setting: disableCustomBoxDrawing"));
DEFINE_INT(minimumWeightDifferenceForBoldFont, 4, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.minimumWeightDifferenceForBoldFont", nil, [NSBundle mainBundle], @"Minimum weight difference between regular and bold font.\nThis affects selection of the bold version of a font. Font weights go from 0 to 9. If no font can be found that has a high enough weight then the regular font will be double-struck with a small offset.", @"Advanced setting: minimumWeightDifferenceForBoldFont"));
DEFINE_FLOAT(underlineCursorHeight, 2, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.underlineCursorHeight", nil, [NSBundle mainBundle], @"Thickness of underline cursor.", @"Advanced setting: underlineCursorHeight"));
DEFINE_BOOL(preferSpeedToFullLigatureSupport, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.preferSpeedToFullLigatureSupport", nil, [NSBundle mainBundle], @"Improves drawing performance at the expense of disallowing alphanumeric characters to belong to ligatures.", @"Advanced setting: preferSpeedToFullLigatureSupport"));
DEFINE_BOOL(enableContextualAlternates, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.enableContextualAlternates", nil, [NSBundle mainBundle], @"Enable contextual alternates (calt) for ligature-capable fonts.\nWhen enabled, uses ligature level 2 which activates calt in addition to standard ligatures. Many coding fonts such as Monaspace, Iosevka, and Cascadia Code require this for their ligatures to work.", @"Advanced setting: enableContextualAlternates"));
DEFINE_BOOL(forceAntialiasingOnRetina, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.forceAntialiasingOnRetina", nil, [NSBundle mainBundle], @"Force text to be anti-aliased on Retina displays.\nEnable this to use non-AA text on non-retina displays, which sometimes looks better.", @"Advanced setting: forceAntialiasingOnRetina"));
DEFINE_BOOL(makeSomePowerlineSymbolsWide, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.makeSomePowerlineSymbolsWide", nil, [NSBundle mainBundle], @"Draw certain Powerline symbols double-width?\nThis matches how most “nerd” fonts render them, but your favorite one might not do this. An example code point that is affected is U+E0B8.", @"Advanced setting: makeSomePowerlineSymbolsWide"));
DEFINE_BOOL(holdScreenDuringPromptRepaint, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.holdScreenDuringPromptRepaint", nil, [NSBundle mainBundle], @"Keep showing the screen as it was while the shell redraws its prompt?\nSome line editors, such as nushell’s, redraw the prompt and command line on every keystroke. When enabled, iTerm2 keeps drawing the screen as it was until the redraw finishes so the command doesn’t blink.", @"Advanced setting: holdScreenDuringPromptRepaint"));

#if ENABLE_LOW_POWER_GPU_DETECTION
DEFINE_BOOL(useLowPowerGPUWhenUnplugged, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useLowPowerGPUWhenUnplugged", nil, [NSBundle mainBundle], @"Metal renderer uses integrated GPU when not connected to power?\nFor this to be effective you must disable “Disable Metal renderer when not connected to power”.", @"Advanced setting: useLowPowerGPUWhenUnplugged"));
#endif

DEFINE_BOOL(underlineHyperlinks, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.underlineHyperlinks", nil, [NSBundle mainBundle], @"Underline OSC 8 hyperlinks", @"Advanced setting: underlineHyperlinks"));
DEFINE_BOOL(solidUnderlines, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.solidUnderlines", nil, [NSBundle mainBundle], @"Use solid underlines?\nWhen disabled, underlines break near text that would intersect them.", @"Advanced setting: solidUnderlines"));
DEFINE_BOOL(useMultiPassUnderlineRenderer, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useMultiPassUnderlineRenderer", nil, [NSBundle mainBundle], @"Use multi-pass underline renderer?\nFixes underline gaps with ligature fonts. Requires restart.", @"Advanced setting: useMultiPassUnderlineRenderer"));
DEFINE_SETTABLE_BOOL(showMetalFPSmeter, ShowMetalFPSmeter, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showMetalFPSmeter", nil, [NSBundle mainBundle], @"Show FPS meter\nRequires Metal renderer", @"Advanced setting: showMetalFPSmeter"));
DEFINE_BOOL(allowHDR, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowHDR", nil, [NSBundle mainBundle], @"Allow HDR effects\nWhen enabled, iTerm2 may render some UI effects, such as the selected tab's outline, brighter than white on an HDR-capable display. Off by default because forcing the display into extended dynamic range can cause hangs on some systems.", @"Advanced setting: allowHDR"));
DEFINE_FLOAT(metalRedrawPeriod, 0.5, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.metalRedrawPeriod", nil, [NSBundle mainBundle], @"GPU renderer redraws at least this often, in seconds.\nThis is to work around a problem where the GPU renderer encounters a lot of latency when drawing for the first time after a short period of inactivity. Set this to a big number to render it ineffectual.", @"Advanced setting: metalRedrawPeriod"));
DEFINE_BOOL(metalKeepWarmWithoutRedrawing, YES_IF_BETA_ELSE_NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.metalKeepWarmWithoutRedrawing", nil, [NSBundle mainBundle], @"Keep the GPU renderer warm without redrawing?\nWhen enabled, the periodic redraw controlled by “GPU renderer redraws at least this often” is replaced by a much cheaper GPU command that touches the resources the last frame used. This reduces CPU usage while idle.", @"Advanced setting: metalKeepWarmWithoutRedrawing"));
DEFINE_BOOL(metalSharedCommandQueue, YES_IF_BETA_ELSE_NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.metalSharedCommandQueue", nil, [NSBundle mainBundle], @"Share one GPU command queue among all sessions?\nWhen disabled, each session’s GPU renderer creates its own command queue. Sharing one queue keeps iTerm2 from running out of command queues when the GPU renderer is turned off and on many times. A change takes effect the next time a session starts using the GPU renderer.", @"Advanced setting: metalSharedCommandQueue"));
DEFINE_BOOL(animateGraphStatusBarComponents, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.animateGraphStatusBarComponents", nil, [NSBundle mainBundle], @"Animate graph-based status bar components?\nTurn this off to reduce CPU/GPU usage in WindowServer.", @"Advanced setting: animateGraphStatusBarComponents"));
DEFINE_BOOL(disableTopRightIndicators, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableTopRightIndicators", nil, [NSBundle mainBundle], @"Disable indicator icons that appear in the top right of a session?\nThis includes the following indicators: maximized pane, broadcast input, coprocess running, alert on next mark, output suppression, zoom, copy mode, and debug logging.", @"Advanced setting: disableTopRightIndicators"));
DEFINE_STRING(nativeRenderingCSSLight, @"", SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.nativeRenderingCSSLight", nil, [NSBundle mainBundle], @"Path to CSS file to customize native drawing (for light background colors).", @"Advanced setting: nativeRenderingCSSLight"));
DEFINE_STRING(nativeRenderingCSSDark, @"", SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.nativeRenderingCSSDark", nil, [NSBundle mainBundle], @"Path to CSS file to customize native drawing (for dark background colors).", @"Advanced setting: nativeRenderingCSSDark"));
DEFINE_BOOL(supportPowerlineExtendedSymbols, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.supportPowerlineExtendedSymbols", nil, [NSBundle mainBundle], @"Include extended symbols when drawing Powerline natively.", @"Advanced setting: supportPowerlineExtendedSymbols"));
DEFINE_BOOL(alwaysUseLineStyleMarks, NO, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alwaysUseLineStyleMarks", nil, [NSBundle mainBundle], @"Always use line-style marks?", @"Advanced setting: alwaysUseLineStyleMarks"));
DEFINE_FLOAT(alphaForDeselectedCommandShade, 0.25, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alphaForDeselectedCommandShade", nil, [NSBundle mainBundle], @"Alpha value for shade that covers areas outside the currently selected command.", @"Advanced setting: alphaForDeselectedCommandShade"));
DEFINE_BOOL(showURLPreviewForSemanticHistory, YES, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showURLPreviewForSemanticHistory", nil, [NSBundle mainBundle], @"Show URL preview on cmd-hover for semantic history matches.", @"Advanced setting: showURLPreviewForSemanticHistory"));
DEFINE_FLOAT(cursorAnimationMinDistance, 150.0, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.cursorAnimationMinDistance", nil, [NSBundle mainBundle], @"When animated cursor movement is enabled, only perform animation if the cursor moves at least this distance in points.", @"Advanced setting: cursorAnimationMinDistance"));
DEFINE_FLOAT(cursorSmearAnimationDuration, 0.1, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.cursorSmearAnimationDuration", nil, [NSBundle mainBundle], @"Duration in seconds for the “Animate large movements” cursor animation.", @"Advanced setting: cursorSmearAnimationDuration"));
DEFINE_FLOAT(cursorAnimationInputWindow, 1.0, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.cursorAnimationInputWindow", nil, [NSBundle mainBundle], @"When animated cursor movement is enabled, only animate a movement that happens within this many seconds of your last keystroke or mouse action.\nThis keeps programs that redraw the screen on their own, like top, from drawing streaks across the screen. Raise it if you use a slow connection.", @"Advanced setting: cursorAnimationInputWindow"));
DEFINE_FLOAT(cursorSlideAnimationDuration, 0.05, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.cursorSlideAnimationDuration", nil, [NSBundle mainBundle], @"Duration in seconds for smooth cursor slide animation.\nThis affects the \"Smooth slide\" cursor movement option.", @"Advanced setting: cursorSlideAnimationDuration"));
DEFINE_INT(cursorSlideAnimationMaxCells, 1, SECTION_DRAWING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.cursorSlideAnimationMaxCells", nil, [NSBundle mainBundle], @"Maximum horizontal distance in cells for smooth cursor slide animation.\nCursor movements larger than this will not animate.", @"Advanced setting: cursorSlideAnimationMaxCells"));

#pragma mark - Semantic History

#define SECTION_SEMANTIC_HISTORY @"Semantic History"

DEFINE_BOOL(ignoreHardNewlinesInURLs, NO, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.ignoreHardNewlinesInURLs", nil, [NSBundle mainBundle], @"Ignore hard newlines for the purposes of locating URLs and file names for Semantic History.\nIf a hard newline occurs at the end of a line then ⌘-click will not see it all unless this setting is turned on. This is useful for some interactive applications. Turning this on will remove newlines from the \\3 and \\4 substitutions.", @"Advanced setting: ignoreHardNewlinesInURLs"));
// Note: square brackets are included for ipv6 addresses like http://[2600:3c03::f03c:91ff:fe96:6a7a]/
DEFINE_STRING(URLCharacterSet, @".?\\/:;$%=&_-,+~#@!*'(（)）|[]", SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.URLCharacterSet", nil, [NSBundle mainBundle], @"Non-alphanumeric characters considered part of a URL or file name for Semantic History.\nLetters and numbers are always considered part of the URL. These non-alphanumeric characters are used in addition for the purposes of figuring out where a URL begins and ends. You must restart iTerm2 for changes to this setting to take effect.", @"Advanced setting: URLCharacterSet"));
DEFINE_STRING(URLCharacterSetExclusions, @"¬", SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.URLCharacterSetExclusions", nil, [NSBundle mainBundle], @"Characters never considered part of a URL.\nThe characters in this string may never occur in a URL; when one is seen that delineates the beginning or end of a URL.", @"Advanced setting: URLCharacterSetExclusions"));
DEFINE_STRING(filenameCharacterSet, @"$@", SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.filenameCharacterSet", nil, [NSBundle mainBundle], @"Non-alphanumeric characters considered part of a filename. Note that URL characters (a separate advanced setting) are also allowed.\nLetters and numbers are always considered part of the URL. These non-alphanumeric characters are used in addition for the purposes of figuring out where a file begins and ends. You must restart iTerm2 for changes to this setting to take effect.", @"Advanced setting: filenameCharacterSet"));
DEFINE_INT(maxSemanticHistoryPrefixOrSuffix, 2000, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.maxSemanticHistoryPrefixOrSuffix", nil, [NSBundle mainBundle], @"Maximum number of bytes of text before and after click location to take into account.\nThis also limits the size of the \\3 and \\4 substitutions.", @"Advanced setting: maxSemanticHistoryPrefixOrSuffix"));
DEFINE_STRING(pathsToIgnore, @"", SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pathsToIgnore", nil, [NSBundle mainBundle], @"Paths to ignore for Semantic History.\nSeparate paths with a comma. Any file under one of these paths will not be openable with Semantic History. It is wise to add network file systems to this list, since they can be very slow.", @"Advanced setting: pathsToIgnore"));
DEFINE_BOOL(showYellowMarkForJobStoppedBySignal, YES, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showYellowMarkForJobStoppedBySignal", nil, [NSBundle mainBundle], @"Use a yellow for a Shell Integration prompt mark when the job is stopped by a signal.", @"Advanced setting: showYellowMarkForJobStoppedBySignal"));
DEFINE_BOOL(conservativeURLGuessing, NO, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.conservativeURLGuessing", nil, [NSBundle mainBundle], @"URLs must contain a scheme?\nEnable this to reduce the number of false positives that semantic history thinks are a URL", @"Advanced setting: conservativeURLGuessing"));
DEFINE_BOOL(requireSlashInURLGuess, YES, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.requireSlashInURLGuess", nil, [NSBundle mainBundle], @"Only consider a two+ part domain-name to be a URL if it also contains a slash.\nThis setting is used when guessing if a string is a URL for semantic history. When enabled, `example.com` would not be considered a URL but `example.com/` would be.", @"Advanced setting: requireSlashInURLGuess"))
DEFINE_STRING(trailingPunctuationMarks, @"!?…)].\"';:,", SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.trailingPunctuationMarks", nil, [NSBundle mainBundle], @"Characters to ignore at the end of a URL", @"Advanced setting: trailingPunctuationMarks"));
DEFINE_STRING(defaultURLScheme, @"https", SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.defaultURLScheme", nil, [NSBundle mainBundle], @"Default URL scheme.\nThis is applied to hostnames that are not a single word.", @"Advanced setting: defaultURLScheme"));
DEFINE_STRING(urlHandlerCommand, @"", SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.urlHandlerCommand", nil, [NSBundle mainBundle], @"Command to run when opening a clicked URL, instead of asking the OS to open it.\nWhen non-empty, this command runs as a silent background task via /bin/sh -c whenever you click a URL (including OSC 8 hyperlinks and auto-detected URLs) that iTerm2 would otherwise hand to the system. This is an interpolated string; use \\(url) for the URL and \\(background) for whether a background open was requested (1 if you held option while clicking, otherwise 0). The command is responsible for opening the URL however it likes (e.g., “open -g \\(url)” to open in the background). When empty, URLs open normally. iTerm2-internal schemes (iterm2:), URL schemes bound to a profile, and Semantic History file links are not affected.", @"Advanced setting: urlHandlerCommand"));
DEFINE_BOOL(restrictSemanticHistoryPrefixAndSuffixToLogicalWindow, YES, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.restrictSemanticHistoryPrefixAndSuffixToLogicalWindow", nil, [NSBundle mainBundle], @"Respect soft boundaries for computing the prefix and suffix text passed to semantic history commands?\nDue to a long-standing bug this did not used to be respected. Soft boundaries were always respected for deciding what text was clicked on, but the prefix and suffix did not. If you have a semantic history command that depends on the bug, you can switch this off to get the pre-3.1.2 behavior.", @"Advanced setting: restrictSemanticHistoryPrefixAndSuffixToLogicalWindow"));
DEFINE_BOOL(enableSemanticHistoryOnNetworkMounts, NO, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.enableSemanticHistoryOnNetworkMounts", nil, [NSBundle mainBundle], @"Enable semantic history for network-mounted filesystems?\nOnly enable this if you know your network-mounted filesystems are really fast and reliable. A slow filesystem may cause the entire iTerm2 app to hang.", @"Advanced setting: enableSemanticHistoryOnNetworkMounts"));
DEFINE_BOOL(prioritizeSmartSelectionActions, NO, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.prioritizeSmartSelectionActions", nil, [NSBundle mainBundle], @"Check smart selection actions before existing files on cmd-click?", @"Advanced setting: prioritizeSmartSelectionActions"));
DEFINE_BOOL(disableSmartSelectionActionsOnClick, NO, SECTION_SEMANTIC_HISTORY, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableSmartSelectionActionsOnClick", nil, [NSBundle mainBundle], @"Disable performing the first matching Smart Selection’s Action on cmd-click?", @"Advanced setting: disableSmartSelectionActionsOnClick"));

#pragma mark - Debugging

#define SECTION_DEBUGGING @"Debugging"

DEFINE_BOOL(startDebugLoggingAutomatically, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.startDebugLoggingAutomatically", nil, [NSBundle mainBundle], @"Start debug logging automatically when iTerm2 is launched.", @"Advanced setting: startDebugLoggingAutomatically"));
DEFINE_BOOL(appendToExistingDebugLog, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.appendToExistingDebugLog", nil, [NSBundle mainBundle], @"Append to existing debug log rather than replacing it.", @"Advanced setting: appendToExistingDebugLog"));
DEFINE_BOOL(logDrawingPerformance, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logDrawingPerformance", nil, [NSBundle mainBundle], @"Log stats about text drawing performance to console.\nUsed for performance testing.", @"Advanced setting: logDrawingPerformance"));
DEFINE_BOOL(showDirtyRectsInLegacyRenderer, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showDirtyRectsInLegacyRenderer.WithPath", nil, [NSBundle mainBundle], @"Outline dirty rects in the legacy renderer with random colors.\nUseful for visually verifying which regions of the text view are being repainted each frame. This affects only the legacy (non-GPU) renderer and does nothing when the GPU (Metal) renderer is active, so it is not a way to tell whether the GPU renderer is engaged. To use it, first turn off “%@”.", @"Advanced setting: showDirtyRectsInLegacyRenderer. The description is shown with the path in place of %@ (iTermSettingsPathReference): %@ is the path to a setting in Settings, such as “Settings › General › Performance › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."));
DEFINE_BOOL(logRestorableStateSize, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logRestorableStateSize", nil, [NSBundle mainBundle], @"Log restorable state size info to /tmp/statesize.*.txt.", @"Advanced setting: logRestorableStateSize"));
DEFINE_BOOL(showBlockBoundaries, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showBlockBoundaries", nil, [NSBundle mainBundle], @"Show line buffer block boundaries (issue 6207)", @"Advanced setting: showBlockBoundaries"));
DEFINE_BOOL(logToSyslog, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logToSyslog", nil, [NSBundle mainBundle], @"Debug logs also write to the system log.", @"Advanced setting: logToSyslog"));
DEFINE_BOOL(logForegroundJobAncestryDiagnostics, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logForegroundJobAncestryDiagnostics", nil, [NSBundle mainBundle], @"Log a detailed trace when a session’s foreground-job ancestor list unexpectedly shrinks.\nWhen an intermediate ancestor (such as the claude CLI) drops out of a tracked session’s foreground-job ancestry for a single process-cache update, log via RLog which pid held the vanished ancestor, whether it is still in the process table, and the full upward walk from the deepest foreground job. Used to diagnose spurious job-ended events that can tear down a Claude Code workgroup. Off by default; turn on only while reproducing an issue.", @"Advanced setting: logForegroundJobAncestryDiagnostics"));
DEFINE_STRING(fakeFullyQualifiedDomainName, @"", SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fakeFullyQualifiedDomainName", nil, [NSBundle mainBundle], @"Override the local hostname used for localhost detection.\nWhen non-empty, the app behaves as though [NSHost fullyQualifiedDomainName] returns this value. Lets you test how localhost detection reacts to a hostname change without actually renaming your computer. Affects hosts reported after you change it; leave empty to use the real hostname.", @"Advanced setting: fakeFullyQualifiedDomainName"));
DEFINE_STRING(fakeBootSessionUUID, @"", SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fakeBootSessionUUID", nil, [NSBundle mainBundle], @"Override this machine’s identity used for OSC 7 machineID localhost detection.\nWhen non-empty, the app behaves as though kern.bootsessionuuid returns this value. Lets you test how machine-identity localhost detection reacts without rebooting. Affects hosts reported after you change it; leave empty to use the real value.", @"Advanced setting: fakeBootSessionUUID"));
DEFINE_BOOL(aiChatVerboseConsoleLogging, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aiChatVerboseConsoleLogging", nil, [NSBundle mainBundle], @"Log AI chat traffic to the system console.\nEmits per-turn user / agent / tool entries via NSLog so you can trace exactly what the agent received and produced. Useful for debugging tool dispatch and history translation. Off by default; turn on only while reproducing an issue.", @"Advanced setting: aiChatVerboseConsoleLogging"));
DEFINE_BOOL(aiChatRawWireLogging, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aiChatRawWireLogging", nil, [NSBundle mainBundle], @"Log raw AI API requests and responses to disk.\nWrites every byte sent to and received from the AI vendor (full request headers, body, streaming chunks, final response, errors, and timing) to ~/Library/Application Support/iTerm2/AIChatWire/. One log file per app launch; rotate or delete it yourself when done. WARNING: the log captures Authorization / API-key headers and full prompt + response content verbatim. Off by default; turn on only while reproducing an issue and delete the files when finished.", @"Advanced setting: aiChatRawWireLogging"));
DEFINE_BOOL(logAITabTitleCorpus, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logAITabTitleCorpus", nil, [NSBundle mainBundle], @"Log AI tab-title generations to a corpus file.\nWhen the AI tab-title component runs the on-device model, append the inputs (foreground job, command line, directory, host, and visible screen), the system prompt used, the model, the generated title, and timing as one JSON line to ~/Library/Application Support/iTerm2/AITabTitleCorpus/corpus.jsonl. Builds a replayable corpus for grading prompts and models offline (see the corpus grader in the AI live harness). WARNING: captures full screen contents verbatim. Off by default; turn on only while collecting data and delete the file when finished.", @"Advanced setting: logAITabTitleCorpus"));
#if DEBUG
// Localization unneeded
DEFINE_STRING(alternateSSHIntegrationScript, @"", SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alternateSSHIntegrationScript", nil, [NSBundle mainBundle], @"Alternate SSH integration python script", @"Advanced setting: alternateSSHIntegrationScript"));
DEFINE_SETTABLE_BOOL(engageLayoutEngineInTerminalWindows, EngageLayoutEngineInTerminalWindows, NO, SECTION_DEBUGGING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.engageLayoutEngineInTerminalWindows", nil, [NSBundle mainBundle], @"Engage Auto Layout in new terminal windows.\nAdds a hidden glass effect view (before macOS 26, a view with constraints) to each new terminal window, which turns on AppKit’s layout engine for the whole window. Use it to check that windows still lay out and resize correctly with the engine on. Development builds only.", @"Advanced setting: engageLayoutEngineInTerminalWindows"));
#endif

#pragma mark - Session

#define SECTION_SESSION @"Session"

DEFINE_BOOL(runJobsInServers, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.runJobsInServers", nil, [NSBundle mainBundle], @"Enable session restoration.\nSession restoration runs jobs in separate processes. They will survive crashes, force quits, and upgrades.\nYou must restart iTerm2 for this change to take effect.", @"Advanced setting: runJobsInServers"));
DEFINE_BOOL(bootstrapDaemon, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.bootstrapDaemon", nil, [NSBundle mainBundle], @"Allow sessions to survive logging out and back in.\nThis breaks the “auth sufficient pam_tid.so” hack some people use to allow sudo to authenticate with Touch ID.", @"Advanced setting: bootstrapDaemon"));

DEFINE_BOOL(killJobsInServersOnQuit, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.killJobsInServersOnQuit", nil, [NSBundle mainBundle], @"User-initiated Quit (⌘Q) of iTerm2 will kill all running jobs.\nApplies only when session restoration is on.", @"Advanced setting: killJobsInServersOnQuit"));
DEFINE_BOOL(keepJobsRunningWhenQuitInstallsUpdate, NO, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.keepJobsRunningWhenQuitInstallsUpdate", nil, [NSBundle mainBundle], @"Keep jobs running when quitting to install a software update.\nWhen quitting iTerm2 will install a downloaded update (after choosing “Install on Quit”, or with the update ready to install), running jobs are left alive so they are restored at the next launch, as happens for “Install and Relaunch”. Applies only when session restoration is on.", @"Advanced setting: keepJobsRunningWhenQuitInstallsUpdate"));
DEFINE_SETTABLE_BOOL(suppressRestartAnnouncement, SuppressRestartAnnouncement, NO, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.suppressRestartAnnouncement", nil, [NSBundle mainBundle], @"Suppress the Restart Session offer.\nWhen a session terminates, it will offer to restart itself. Turn this on to suppress the offer permanently.", @"Advanced setting: suppressRestartAnnouncement"));
DEFINE_SETTABLE_BOOL(offerToResumeAgentConversations, OfferToResumeAgentConversations, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.offerToResumeAgentConversations", nil, [NSBundle mainBundle], @"Offer to resume Claude Code and Codex conversations that a restart ended.\nWhen a restored session had to start a new shell because its job is gone, as after rebooting, and the Claude Code integration had reported a conversation running there, show a banner offering to resume it.", @"Advanced setting: offerToResumeAgentConversations"));
DEFINE_INT_ENUM(resumeReportedPrograms, 0, (@[ NSLocalizedStringWithDefaultValue(@"AdvancedSetting.resumeReportedPrograms.Ask", nil, [NSBundle mainBundle], @"Ask", @"Option of the resumeReportedPrograms advanced setting: ask once after a restart"), NSLocalizedStringWithDefaultValue(@"AdvancedSetting.resumeReportedPrograms.Always", nil, [NSBundle mainBundle], @"Always", @"Option of the resumeReportedPrograms advanced setting: resume without asking"), NSLocalizedStringWithDefaultValue(@"AdvancedSetting.resumeReportedPrograms.Never", nil, [NSBundle mainBundle], @"Never", @"Option of the resumeReportedPrograms advanced setting: never resume") ]), SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.resumeReportedPrograms", nil, [NSBundle mainBundle], @"Resume programs that reported how to (OSC 7577) when a restart ended them?\n“Ask” asks once after the restart, for all restored sessions together. “Never” also stops iTerm2 from giving programs the OSC7577_TOKEN they report with.", @"Advanced setting: resumeReportedPrograms"));
// The question after a restart sets it when the user picks “Always Resume Without Asking”.
+ (void)setResumeReportedPrograms:(int)value {
    iTermAdvancedSettingStore(&sAdvancedSetting_resumeReportedPrograms, @(value));
    [[iTermUserDefaults userDefaults] setObject:@(value) forKey:[self resumeReportedProgramsUserDefaultsKey]];
}
DEFINE_BOOL(showSessionRestoredBanner, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showSessionRestoredBanner", nil, [NSBundle mainBundle], @"When restoring a session without restoring a running job, draw a banner saying “Session Contents Restored” below the restored contents.", @"Advanced setting: showSessionRestoredBanner"));
DEFINE_DEPRECATED_STRING(autoLogFormat,
                         @"\\(creationTimeString).\\(profileName).\\(termid).\\(iterm2.pid).\\(autoLogId).log", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.autoLogFormat", nil, [NSBundle mainBundle], @"Format for automatic session log filenames.\nSee the Badges documentation for supported substitutions.", @"Advanced setting: autoLogFormat"));
DEFINE_BOOL(autologAppends, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.autologAppends", nil, [NSBundle mainBundle], @"Automatic session logging appends to existing files.\nWhen set to No, the file will be overwritten instead.", @"Advanced setting: autologAppends"));
DEFINE_STRING(logTimestampFormat, @"yyyy-MM-dd hh.mm.ss.SSS", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logTimestampFormat", nil, [NSBundle mainBundle], @"Format for log timestamps. See Unicode TR 35-31 for syntax.\nYou must restart iTerm2 for changes to this setting to take effect.", @"Advanced setting: logTimestampFormat"));
DEFINE_SETTABLE_BOOL(focusNewSplitPaneWithFocusFollowsMouse, FocusNewSplitPaneWithFocusFollowsMouse, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.focusNewSplitPaneWithFocusFollowsMouse", nil, [NSBundle mainBundle], @"When focus follows mouse is enabled, should new split panes automatically be focused?", @"Advanced setting: focusNewSplitPaneWithFocusFollowsMouse"));
DEFINE_BOOL(NoSyncSuppressRestartSessionConfirmationAlert, NO, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.NoSyncSuppressRestartSessionConfirmationAlert", nil, [NSBundle mainBundle], @"Suppress restart session confirmation alert.\nDon't ask for a confirmation when manually restarting a session.", @"Advanced setting: NoSyncSuppressRestartSessionConfirmationAlert"));
DEFINE_BOOL(showAutomaticProfileSwitchingBanner, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showAutomaticProfileSwitchingBanner", nil, [NSBundle mainBundle], @"Show a “Switched to profile” message when Automatic Profile Switching activates.", @"Advanced setting: showAutomaticProfileSwitchingBanner"));
DEFINE_BOOL(preserveFontSizeOnAutomaticProfileSwitch, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.preserveFontSizeOnAutomaticProfileSwitch", nil, [NSBundle mainBundle], @"Preserve font zoom level when Automatic Profile Switching changes profiles.", @"Advanced setting: preserveFontSizeOnAutomaticProfileSwitch"));
DEFINE_BOOL(autoLockSessionNameOnEdit, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.autoLockSessionNameOnEdit", nil, [NSBundle mainBundle], @"Auto-lock session name after editing it.", @"Advanced setting: autoLockSessionNameOnEdit"));
DEFINE_BOOL(aiGeneratedTabTitles, NO, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aiGeneratedTabTitles", nil, [NSBundle mainBundle], @"Name tabs after the work on screen, using on-device AI?\nWhen enabled, the session variable “aiTitle” holds a short name for the task visible in the session, which you can show by adding the “AI-generated name” title component or using \\(session.aiTitle) in a custom title format. Requires Apple Intelligence; the screen contents never leave this Mac, and no API key is used.", @"Advanced setting: aiGeneratedTabTitles"));
DEFINE_FLOAT(timeoutForDaemonAttachment, 10, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.timeoutForDaemonAttachment", nil, [NSBundle mainBundle], @"How long to wait when trying to attach to an iTerm daemon at startup when restoring windows (in seconds)?", @"Advanced setting: timeoutForDaemonAttachment"));
DEFINE_BOOL(logTimestampsWithPlainText, YES, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logTimestampsWithPlainText", nil, [NSBundle mainBundle], @"When logging plain text, include timestamps for each line?", @"Advanced setting: logTimestampsWithPlainText"));
DEFINE_STRING(composerClearSequence, @"0x15 0x0b", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.composerClearSequence", nil, [NSBundle mainBundle], @"Hex codes to send to clear the command line when entering the composer.\n0x15 is ^U, 0x0b is ^K.", @"Advanced setting: composerClearSequence"));
DEFINE_BOOL(alwaysUseStatusBarComposer, NO, SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alwaysUseStatusBarComposer", nil, [NSBundle mainBundle], @"Temporarily add a composer to the status bar instead of opening the large composer view when a status bar is present.", @"Advanced setting: alwaysUseStatusBarComposer"));
DEFINE_STRING(successSound, @"", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.successSound", nil, [NSBundle mainBundle], @"When Alert on Next Mark is configured to play a sound, use a file with this name for successful completion of the previous command.\nYou can name a system sound or a file in ~/Library/Sounds.", @"Advanced setting: successSound"));
DEFINE_STRING(errorSound, @"", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.errorSound", nil, [NSBundle mainBundle], @"When Alert on Next Mark is configured to play a sound, use a file with this name for erroneous completion of the previous command.\nYou can name a system sound or a file in ~/Library/Sounds.", @"Advanced setting: errorSound"));
DEFINE_STRING(sessionEndMessageText, @"", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sessionEndMessageText", nil, [NSBundle mainBundle], @"Text displayed when a session ends. Leave empty to use default.", @"Advanced setting: sessionEndMessageText"));
DEFINE_STRING(sessionEndMessageDividerCharacter, @"", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sessionEndMessageDividerCharacter", nil, [NSBundle mainBundle], @"Character to use for divider lines in session end messages. Leave empty to use secure default (BrokenPipeDivider image). Examples: ━ ─ ═ ╌ ┄", @"Advanced setting: sessionEndMessageDividerCharacter"));
DEFINE_STRING(sessionRestartedMessageText, @"Session Restarted", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sessionRestartedMessageText", nil, [NSBundle mainBundle], @"Text displayed when a session is restarted.", @"Advanced setting: sessionRestartedMessageText"));
DEFINE_STRING(sessionFinishedMessageText, @"Finished", SECTION_SESSION, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sessionFinishedMessageText", nil, [NSBundle mainBundle], @"Text displayed when a short-lived session finishes.", @"Advanced setting: sessionFinishedMessageText"));

#pragma mark - Windows

#define SECTION_WINDOWS @"Windows"

DEFINE_BOOL(openFileInNewWindows, NO, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openFileInNewWindows", nil, [NSBundle mainBundle], @"DEPRECATED: Use “How should new instances be opened” instead.\nOpen files in new windows, not new tabs or split panes.\nThis affects shell scripts opened from Finder, for example. See also “Open files in split panes”.", @"Advanced setting: openFileInNewWindows"));
DEFINE_BOOL(openFileInSplitPanes, NO, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openFileInSplitPanes", nil, [NSBundle mainBundle], @"DEPRECATED: Use “How should new instances be opened” instead.\nOpen files in split panes.\nThis affects shell scripts opened from Finder, for example. You must set “Open files in new windows, not new tabs” to “No” for this to take effect. See also “When opening a file in a split pane, should it be a vertical split?”", @"Advanced setting: openFileInSplitPanes"));
DEFINE_BOOL(openFileInVerticalSplitPane, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.openFileInVerticalSplitPane", nil, [NSBundle mainBundle], @"DEPRECATED: Use “How should new instances be opened” instead.\nWhen opening a file in a split pane, should it be a vertical split?", @"Advanced setting: openFileInVerticalSplitPane"))
DEFINE_INT(newInstanceOpenStyle, -1, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.newInstanceOpenStyle", nil, [NSBundle mainBundle], @"How should new instances be opened when triggered by scripts or external applications?\n-1: Use legacy settings (default)\n0: New Window\n1: New Tab\n2: Vertical Split Pane\n3: Horizontal Split Pane\n4: Floating Pane\nThis provides a unified setting for controlling external instance creation.", @"Advanced setting: newInstanceOpenStyle"))
DEFINE_BOOL(disableWindowSizeSnap, NO, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableWindowSizeSnap", nil, [NSBundle mainBundle], @"Terminal windows resize smoothly.\nDisables snapping to character grid. Holding Control will temporarily disable snap-to-grid.", @"Advanced setting: disableWindowSizeSnap"));
DEFINE_BOOL(profilesWindowJoinsActiveSpace, NO, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.profilesWindowJoinsActiveSpace", nil, [NSBundle mainBundle], @"If the Profiles window is open, it always moves to join the active Space.\nYou must restart iTerm2 for a change in this setting to take effect.", @"Advanced setting: profilesWindowJoinsActiveSpace"));
DEFINE_BOOL(darkThemeHasBlackTitlebar, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.darkThemeHasBlackTitlebar", nil, [NSBundle mainBundle], @"Dark themes give terminal windows black title bars by default.", @"Advanced setting: darkThemeHasBlackTitlebar"));
DEFINE_BOOL(fontChangeAffectsBroadcastingSessions, NO, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fontChangeAffectsBroadcastingSessions", nil, [NSBundle mainBundle], @"Should growing or shrinking the font in a session that's broadcasting input affect all session that broadcast input?\nThis only applies to changing the font size with Make Text Bigger, Make Text Normal Size, and Make Text Smaller", @"Advanced setting: fontChangeAffectsBroadcastingSessions"));
DEFINE_BOOL(serializeOpeningMultipleFullScreenWindows, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.serializeOpeningMultipleFullScreenWindows", nil, [NSBundle mainBundle], @"When opening multiple fullscreen windows, enter fullscreen one window at a time.", @"Advanced setting: serializeOpeningMultipleFullScreenWindows"));
DEFINE_BOOL(trackingRunloopForLiveResize, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.trackingRunloopForLiveResize", nil, [NSBundle mainBundle], @"Use a tracking runloop for live resizing.\nThis allows the terminal to redraw during a resizing drag.", @"Advanced setting: trackingRunloopForLiveResize"));
DEFINE_BOOL(restoreWindowsWithinScreens, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.restoreWindowsWithinScreens", nil, [NSBundle mainBundle], @"When restoring a window arrangement, ensure windows are entirely within the bounds of the current displays.", @"Advanced setting: restoreWindowsWithinScreens"))
DEFINE_FLOAT(extraSpaceBeforeCompactTopTabBar, 0, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.extraSpaceBeforeCompactTopTabBar", nil, [NSBundle mainBundle], @"Amount of extra space (in points) between stoplight buttons and inline tab bar.\nThis only takes effect for the Compact and Minimal themes when the tab bar is visible and located at the top of the window.", @"Advanced setting: extraSpaceBeforeCompactTopTabBar"));
DEFINE_FLOAT(compactTabBarStoplightButtonsWidth, 75, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.compactTabBarStoplightButtonsWidth", nil, [NSBundle mainBundle], @"Width (in points) reserved for the window buttons (close/minimize/zoom) before the inline tab bar.\nThe default is 75. Reduce it to move tab content closer to the buttons, or increase it for more breathing room. This only takes effect for the Compact and Minimal themes when the tab bar is visible and located at the top of the window. Setting it smaller than the buttons themselves will let tabs overlap them.", @"Advanced setting: compactTabBarStoplightButtonsWidth"));
DEFINE_BOOL(workAroundMultiDisplayOSBug, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.workAroundMultiDisplayOSBug", nil, [NSBundle mainBundle], @"Work around a macOS bug where the OS moves windows to the first display for no good reason.", @"Advanced setting: workAroundMultiDisplayOSBug"));
DEFINE_BOOL(disableDocumentedEditedIndicator, NO, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableDocumentedEditedIndicator", nil, [NSBundle mainBundle], @"Disable documented edited indicator (black dot in close button)", @"Advanced setting: disableDocumentedEditedIndicator"));
DEFINE_BOOL(showWindowTitleWhenTabBarInvisible, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showWindowTitleWhenTabBarInvisible", nil, [NSBundle mainBundle], @"Show window title when the tab bar is not visible?\nWhen disabled, the tab's title will be shown where the window title would normally go.", @"Advanced setting: showWindowTitleWhenTabBarInvisible"));
DEFINE_INT_ENUM(showWindowNameBesideTabs, iTermWindowNameBesideTabsModeWhenCustom, (@[ NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showWindowNameBesideTabs.Never", nil, [NSBundle mainBundle], @"Never", @"Window-name-beside-tabs option"), NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showWindowNameBesideTabs.WhenCustom", nil, [NSBundle mainBundle], @"When a custom name is set", @"Window-name-beside-tabs option"), NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showWindowNameBesideTabs.Always", nil, [NSBundle mainBundle], @"Always", @"Window-name-beside-tabs option") ]), SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showWindowNameBesideTabs", nil, [NSBundle mainBundle], @"Show the window name beside the tabs in the Compact and Minimal themes?\nThose themes have no title bar, so the window name is otherwise only visible when the tab bar is hidden. “When a custom name is set” (the default) shows it only after you name the window with Window > Edit Window Title, leaving windows you have not named unchanged. “Always” also shows the automatic title. In “When a custom name is set” mode, the automatic title is also shown atop a left tab bar, and atop a right one whenever the window number or proxy icon is, since it takes no room from the tabs there. This has no effect in themes that have a title bar.", @"Advanced setting: showWindowNameBesideTabs"));
DEFINE_BOOL(squareWindowCorners, NO, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.squareWindowCorners", nil, [NSBundle mainBundle], @"Windows have square corners.\nThis is only for users who have already hacked macOS to remove rounded corners. You must restart iTerm2 after changing this setting for it to take effect.", @"Advanced setting: squareWindowCorners"));
DEFINE_STRING(windowBorderColor, @"", SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.windowBorderColor", nil, [NSBundle mainBundle], @"Border color for focused windows.\nShould be a web-style color, #rrggbb, or #rrggbbaa to also set opacity. You can also use p3#rrggbb or p3#rrggbbaa for p3 color space. Without an alpha component the border is drawn at 75% opacity. Requires “Show border around windows” with no title bar. Leave empty for the default color.", @"Advanced setting: windowBorderColor"));
DEFINE_STRING(windowBorderColorUnfocused, @"", SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.windowBorderColorUnfocused", nil, [NSBundle mainBundle], @"Border color for unfocused windows.\nShould be a web-style color, #rrggbb, or #rrggbbaa to also set opacity. You can also use p3#rrggbb or p3#rrggbbaa for p3 color space. Without an alpha component the border is drawn at 75% opacity. Leave empty to match the focused color.", @"Advanced setting: windowBorderColorUnfocused"));
DEFINE_BOOL(useShortcutAccessoryViewController, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useShortcutAccessoryViewController", nil, [NSBundle mainBundle], @"Show window number in titlebar accessory?", @"Advanced setting: useShortcutAccessoryViewController"));
DEFINE_BOOL(includeShortcutInWindowsMenu, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.includeShortcutInWindowsMenu", nil, [NSBundle mainBundle], @"Include keyboard shortcut for windows in Window menu?", @"Advanced setting: includeShortcutInWindowsMenu"));
DEFINE_FLOAT(toolbeltFontSize, 0, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.toolbeltFontSize", nil, [NSBundle mainBundle], @"Toolbelt font size in points.\nSet to 0 to use the system default. Changing this setting does not affect existing windows.", @"Advanced setting: toolbeltFontSize"));
DEFINE_STRING(toolbeltFont, @"Menlo", SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.toolbeltFont", nil, [NSBundle mainBundle], @"Toolbelt font family name", @"Advanced setting: toolbeltFont"));
DEFINE_FLOAT(fakeNotchHeight, 0, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fakeNotchHeight", nil, [NSBundle mainBundle], @"Simulated notch height", @"Advanced setting: fakeNotchHeight"));
DEFINE_STRING(splitPaneColor, @"", SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneColor", nil, [NSBundle mainBundle], @"Custom color for split pane dividers. Leave empty to use default color.\nThis should be an HTML-style color, like #aabbcc.", @"Advanced setting: splitPaneColor"));
DEFINE_FLOAT(splitPaneDividerWidth, 0, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.splitPaneDividerWidth", nil, [NSBundle mainBundle], @"Custom width for split pane dividers in points (1-5). Set to 0 to use default width.", @"Advanced setting: splitPaneDividerWidth"));
DEFINE_STRING(paneTitleBarBackgroundColor, @"", SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.paneTitleBarBackgroundColor", nil, [NSBundle mainBundle], @"Custom background color for pane title bars. Leave empty to use default color.\nThis should be an HTML-style color, like #aabbcc.", @"Advanced setting: paneTitleBarBackgroundColor"));
DEFINE_STRING(paneTitleBarTextColor, @"", SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.paneTitleBarTextColor", nil, [NSBundle mainBundle], @"Custom text color for pane title bars. Leave empty to use default color.\nThis should be an HTML-style color, like #aabbcc.", @"Advanced setting: paneTitleBarTextColor"));
DEFINE_BOOL(bordersOnlyInLightMode, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.bordersOnlyInLightMode", nil, [NSBundle mainBundle], @"Opaque windows have a border only in light mode.\nThis setting modifies “Show border around windows”. Borders in opaque windows in dark mode are ugly and the OS draws one that is pretty serviceable. Enable this if you have trouble seeing them.", @"Advanced setting: bordersOnlyInLightMode"))
DEFINE_BOOL(allowLiveResize, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowLiveResize", nil, [NSBundle mainBundle], @"Allow window resizing by dragging edges and corners?", @"Advanced setting: allowLiveResize"));
DEFINE_SETTABLE_BOOL(showSecureKeyboardEntryIndicator, ShowSecureKeyboardEntryIndicator, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showSecureKeyboardEntryIndicator", nil, [NSBundle mainBundle], @"Show secure keyboard entry indicator?", @"Advanced setting: showSecureKeyboardEntryIndicator"));
DEFINE_BOOL(leftAlignTitleBarMinimalTahoe, YES, SECTION_WINDOWS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.leftAlignTitleBarMinimalTahoe", nil, [NSBundle mainBundle], @"Left-align title bar in Minimal and Compact themes in macOS 26 and later?", @"Advanced setting: leftAlignTitleBarMinimalTahoe"));

#pragma mark tmux

#define SECTION_TMUX @"Tmux Integration"

DEFINE_BOOL(noSyncNewWindowOrTabFromTmuxOpensTmux, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNewWindowOrTabFromTmuxOpensTmux", nil, [NSBundle mainBundle], @"Suppress alert asking what kind of tab/window to open in tmux integration. Affects both windows and tabs.\nThis setting predates having separate settings for windows vs tabs. If it is off, then the two new settings will take effect.", @"Advanced setting: noSyncNewWindowOrTabFromTmuxOpensTmux"));
DEFINE_BOOL(noSyncNewWindowFromTmuxOpensTmux, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNewWindowFromTmuxOpensTmux", nil, [NSBundle mainBundle], @"Suppress alert asking what kind of window to open in tmux integration.\nNOTE: This only takes effect if the now-deprecated “Suppress alert asking what kind of tab/window to open in tmux integration” setting is off.", @"Advanced setting: noSyncNewWindowFromTmuxOpensTmux"));
DEFINE_BOOL(noSyncNewTabFromTmuxOpensTmux, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNewTabFromTmuxOpensTmux", nil, [NSBundle mainBundle], @"Suppress alert asking what kind of tab to open in tmux integration.\nNOTE: This only takes effect if the now-deprecated “Suppress alert asking what kind of tab/window to open in tmux integration” setting is off.", @"Advanced setting: noSyncNewTabFromTmuxOpensTmux"));
DEFINE_BOOL(tolerateUnrecognizedTmuxCommands, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tolerateUnrecognizedTmuxCommands", nil, [NSBundle mainBundle], @"Tolerate unrecognized commands from server.\nIf disabled, an unknown command from tmux (such as output from ssh or wall) will end the session. Turning this off helps detect dead ssh sessions.", @"Advanced setting: tolerateUnrecognizedTmuxCommands"));
DEFINE_BOOL(useBlackFillerColorForTmuxInFullScreen, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useBlackFillerColorForTmuxInFullScreen", nil, [NSBundle mainBundle], @"Use black for filler area in tmux windows in full screen.", @"Advanced setting: useBlackFillerColorForTmuxInFullScreen"));
DEFINE_SETTABLE_OPTIONAL_BOOL(tmuxWindowsShouldCloseAfterDetach, TmuxWindowsShouldCloseAfterDetach, nil, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tmuxWindowsShouldCloseAfterDetach.WithPath", nil, [NSBundle mainBundle], @"Close tmux windows after detaching?\nThis only takes effect when “%@” is set to “No Action”.", @"Advanced setting: tmuxWindowsShouldCloseAfterDetach. The description is shown with the path in place of %@ (iTermSettingsPathReference): %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."));
DEFINE_BOOL(disableTmuxWindowPositionRestoration, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableTmuxWindowPositionRestoration", nil, [NSBundle mainBundle], @"Disable window position restoration in tmux integration.", @"Advanced setting: disableTmuxWindowPositionRestoration"));
DEFINE_BOOL(disableTmuxWindowResizing, YES, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableTmuxWindowResizing", nil, [NSBundle mainBundle], @"Don't automatically resize tmux windows", @"Advanced setting: disableTmuxWindowResizing"));
DEFINE_INT_ENUM(anonymousTmuxWindowsOpenInCurrentWindow, iTermOpenAnonymousTmuxWindowLocationFocusedWindow, (@[ NSLocalizedStringWithDefaultValue(@"AdvancedSetting.anonymousTmuxWindowsOpen.NewWindow", nil, [NSBundle mainBundle], @"New window", @"tmux window placement option"), NSLocalizedStringWithDefaultValue(@"AdvancedSetting.anonymousTmuxWindowsOpen.FocusedWindow", nil, [NSBundle mainBundle], @"Focused window", @"tmux window placement option"), NSLocalizedStringWithDefaultValue(@"AdvancedSetting.anonymousTmuxWindowsOpen.TopmostSessionWindow", nil, [NSBundle mainBundle], @"Topmost session window", @"tmux window placement option") ]), SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.anonymousTmuxWindowsOpenInCurrentWindow", nil, [NSBundle mainBundle], @"Where should new tmux windows not created by iTerm2 open?\n“Focused window” (the default) attaches the window as a tab of whichever iTerm2 window currently has keyboard focus. “Topmost session window” attaches it to the frontmost iTerm2 window that already shows a tab from this tmux session, regardless of focus.", @"Advanced setting: anonymousTmuxWindowsOpenInCurrentWindow"));
DEFINE_BOOL(pollForTmuxForegroundJob, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pollForTmuxForegroundJob", nil, [NSBundle mainBundle], @"Poll for foreground job name in tmux integration with tmux < 3.2?\nThis enables tab icons but can cause a lot of background traffic. This has no effect in tmux 3.2 and later, where polling is unnecessary.", @"Advanced setting: pollForTmuxForegroundJob"));
DEFINE_STRING(tmuxTitlePrefix, @"↣ ", SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tmuxTitlePrefix", nil, [NSBundle mainBundle], @"Insert this string at the start of tab and window titles to indicate tmux integration.", @"Advanced setting: tmuxTitlePrefix"));
DEFINE_BOOL(tmuxIncludeClientNameInWindowTitle, YES, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tmuxIncludeClientNameInWindowTitle", nil, [NSBundle mainBundle], @"When using tmux integration, should the tmux client name (typically the name of the attaching session or the host name) appear in brackets in the window title?", @"Advanced setting: tmuxIncludeClientNameInWindowTitle"));
DEFINE_BOOL(rememberTmuxWindowSizes, YES, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.rememberTmuxWindowSizes", nil, [NSBundle mainBundle], @"Remember window sizes in tmux integration?\nRequires tmux 2.9 or later. The “variable window size” advanced setting must be enabled.", @"Advanced setting: rememberTmuxWindowSizes"));
DEFINE_BOOL(tmuxWindowsOpenInBackground, NO, SECTION_TMUX, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tmuxWindowsOpenInBackground", nil, [NSBundle mainBundle], @"Open tmux windows and tabs in the background?\nWhen enabled, attaching with tmux -CC (or when tmux creates a new window) will reveal the window or tab without moving keyboard focus to it. Focus stays on the attaching session.", @"Advanced setting: tmuxWindowsOpenInBackground"));

#define SECTION_SSH @"SSH Integration"

DEFINE_STRING(unameCommand, @"uname -s", SECTION_SSH, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.unameCommand", nil, [NSBundle mainBundle], @"Command used to set the `uname` variable.\nThe main use of this is to use in the AI prompt so the language model knows the operating system.", @"Advanced setting: unameCommand"));
DEFINE_BOOL(sshFlowControl, YES, SECTION_SSH, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sshFlowControl", nil, [NSBundle mainBundle], @"Pace output from remote hosts.\nWith SSH Integration, iTerm2 tells the remote host how much output to send, so a program that prints a lot cannot fill the connection’s buffers, and Control-C takes effect at once instead of after the buffered output. Takes effect for new connections.", @"Advanced setting: sshFlowControl"));
DEFINE_SETTABLE_BOOL(showSSHFlowControlMonitor, ShowSSHFlowControlMonitor, NO, SECTION_SSH, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showSSHFlowControlMonitor", nil, [NSBundle mainBundle], @"Show a window with SSH Integration’s flow control state.\nFor the current session’s connection and every connection nested in it: the credit outstanding, the measured delays and rates, and charts of the last minute. Closing the window turns this off.", @"Advanced setting: showSSHFlowControlMonitor"));
DEFINE_STRING(validCharactersInSSHUserNames, @"_-+.", SECTION_SSH, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.validCharactersInSSHUserNames", nil, [NSBundle mainBundle], @"Valid characters in SSH user names\nAlphanumerics are always valid. This specifies other valid characters.", @"Advanced setting: validCharactersInSSHUserNames"));

#pragma mark Warnings

#define SECTION_WARNINGS @"Warnings"

DEFINE_BOOL(neverWarnAboutMeta, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.neverWarnAboutMeta.WithPath", nil, [NSBundle mainBundle], @"Suppress a warning when an ⌥ key is set to act as Meta in “%@”.", @"Advanced setting: neverWarnAboutMeta. The description is shown with the path in place of %@ (iTermSettingsPathReference): %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."));
DEFINE_BOOL(neverWarnAboutSpaces, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.neverWarnAboutSpaces", nil, [NSBundle mainBundle], @"Suppress a warning about how to configure Spaces when setting a window's Space.", @"Advanced setting: neverWarnAboutSpaces"));
DEFINE_BOOL(neverWarnAboutOverrides, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.neverWarnAboutOverrides", nil, [NSBundle mainBundle], @"Suppress a warning about a change to a Profile key setting that overrides a global setting.", @"Advanced setting: neverWarnAboutOverrides"));
DEFINE_BOOL(neverWarnAboutPossibleOverrides, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.neverWarnAboutPossibleOverrides", nil, [NSBundle mainBundle], @"Suppress a warning about a change to a global key that's overridden by a Profile.", @"Advanced setting: neverWarnAboutPossibleOverrides"));
DEFINE_BOOL(noSyncNeverRemindPrefsChangesLostForUrl, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNeverRemindPrefsChangesLostForUrl", nil, [NSBundle mainBundle], @"Suppress changed-setting warning when settings are loaded from a URL.", @"Advanced setting: noSyncNeverRemindPrefsChangesLostForUrl"));
DEFINE_BOOL(noSyncNeverRemindPrefsChangesLostForFile, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNeverRemindPrefsChangesLostForFile", nil, [NSBundle mainBundle], @"Suppress changed-setting warning when settings are loaded from a custom folder.", @"Advanced setting: noSyncNeverRemindPrefsChangesLostForFile"));
DEFINE_SETTABLE_BOOL(noSyncSuppressAnnyoingBellOffer, NoSyncSuppressAnnyoingBellOffer, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressAnnyoingBellOffer", nil, [NSBundle mainBundle], @"Suppress offer to silence bell when it rings too much.", @"Advanced setting: noSyncSuppressAnnyoingBellOffer"));

DEFINE_BOOL(suppressMultilinePasteWarningWhenPastingOneLineWithTerminalNewline, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.suppressMultilinePasteWarningWhenPastingOneLineWithTerminalNewline", nil, [NSBundle mainBundle], @"Suppress warning about multi-line paste when pasting a single line ending with a newline.\nThis suppresses all multi-line paste warnings when a single line is being pasted.", @"Advanced setting: suppressMultilinePasteWarningWhenPastingOneLineWithTerminalNewline"));
DEFINE_BOOL(suppressMultilinePasteWarningWhenNotAtShellPrompt, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.suppressMultilinePasteWarningWhenNotAtShellPrompt", nil, [NSBundle mainBundle], @"Suppress warning about multi-line paste when not at prompt.\nRequires Shell Integration to be installed.", @"Advanced setting: suppressMultilinePasteWarningWhenNotAtShellPrompt"));
DEFINE_BOOL(noSyncSuppressBroadcastInputWarning, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressBroadcastInputWarning", nil, [NSBundle mainBundle], @"Suppress warning about broadcasting input.", @"Advanced setting: noSyncSuppressBroadcastInputWarning"));
DEFINE_SETTABLE_BOOL(noSyncSuppressCaptureOutputRequiresShellIntegrationWarning, NoSyncSuppressCaptureOutputRequiresShellIntegrationWarning, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressCaptureOutputRequiresShellIntegrationWarning", nil, [NSBundle mainBundle], @"Suppress warning “Shell Integration is required for Capture Output.”", @"Advanced setting: noSyncSuppressCaptureOutputRequiresShellIntegrationWarning"));
DEFINE_SETTABLE_BOOL(noSyncSuppressCaptureOutputToolNotVisibleWarning, NoSyncSuppressCaptureOutputToolNotVisibleWarning, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressCaptureOutputToolNotVisibleWarning", nil, [NSBundle mainBundle], @"Suppress warning that the Captured Output tool is not visible.", @"Advanced setting: noSyncSuppressCaptureOutputToolNotVisibleWarning"));
DEFINE_BOOL(closingTmuxWindowKillsTmuxWindows, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.closingTmuxWindowKillsTmuxWindows", nil, [NSBundle mainBundle], @"Suppress kill/hide dialog when closing a tmux window.", @"Advanced setting: closingTmuxWindowKillsTmuxWindows"));
DEFINE_BOOL(closingTmuxTabKillsTmuxWindows, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.closingTmuxTabKillsTmuxWindows", nil, [NSBundle mainBundle], @"Suppress kill/hide dialog when closing a tmux tab.", @"Advanced setting: closingTmuxTabKillsTmuxWindows"));
DEFINE_BOOL(aboutToPasteTabsWithCancel, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aboutToPasteTabsWithCancel", nil, [NSBundle mainBundle], @"Suppress warning when pasting tabs with offer to convert them to spaces or perform advanced paste.", @"Advanced setting: aboutToPasteTabsWithCancel"));

DEFINE_FLOAT(shortLivedSessionDuration, 3, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.shortLivedSessionDuration", nil, [NSBundle mainBundle], @"Warn about short-lived sessions that live less than this many seconds.", @"Advanced setting: shortLivedSessionDuration"));

DEFINE_SETTABLE_BOOL(noSyncDoNotWarnBeforeMultilinePaste, NoSyncDoNotWarnBeforeMultilinePaste, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncDoNotWarnBeforeMultilinePaste", nil, [NSBundle mainBundle], @"Suppress warning about multi-line pastes (or a single line ending in a newline).\nThis applies whether you are at the shell prompt or not, provided two or more lines are being pasted.", @"Advanced setting: noSyncDoNotWarnBeforeMultilinePaste"));
DEFINE_SETTABLE_BOOL(noSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPrompt, NoSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPrompt, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPrompt", nil, [NSBundle mainBundle], @"Suppress warning about pasting a single line ending in a newline when at the shell prompt.\nThis requires Shell Integration to be installed.", @"Advanced setting: noSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPrompt"));

DEFINE_BOOL(noSyncReplaceProfileWarning, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncReplaceProfileWarning", nil, [NSBundle mainBundle], @"Suppress warning about copying a session's settings over a Profile", @"Advanced setting: noSyncReplaceProfileWarning"));
DEFINE_OPTIONAL_BOOL(noSyncTurnOffFocusReportingOnHostChange, nil, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncTurnOffFocusReportingOnHostChange", nil, [NSBundle mainBundle], @"Always turn off focus reporting when host changes?", @"Advanced setting: noSyncTurnOffFocusReportingOnHostChange"));
DEFINE_OPTIONAL_BOOL(noSyncTurnOffMouseReportingOnHostChange, nil, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncTurnOffMouseReportingOnHostChange", nil, [NSBundle mainBundle], @"Always turn off mouse reporting when host changes?", @"Advanced setting: noSyncTurnOffMouseReportingOnHostChange"));
DEFINE_OPTIONAL_BOOL(noSyncTurnOffBracketedPasteOnHostChange, nil, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncTurnOffBracketedPasteOnHostChange", nil, [NSBundle mainBundle], @"Always turn off paste bracketing when host changes?", @"Advanced setting: noSyncTurnOffBracketedPasteOnHostChange"));
DEFINE_SETTABLE_BOOL(noSyncSuppressClipboardAccessDeniedWarning, NoSyncSuppressClipboardAccessDeniedWarning, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressClipboardAccessDeniedWarning", nil, [NSBundle mainBundle], @"Suppress the notification that the terminal attempted to access the clipboard but it was denied?", @"Advanced setting: noSyncSuppressClipboardAccessDeniedWarning"));
DEFINE_SETTABLE_BOOL(noSyncSuppressMissingProfileInArrangementWarning, NoSyncSuppressMissingProfileInArrangementWarning, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressMissingProfileInArrangementWarning", nil, [NSBundle mainBundle], @"Suppress the notification that a restored session’s profile no longer exists?", @"Advanced setting: noSyncSuppressMissingProfileInArrangementWarning"));
DEFINE_SETTABLE_BOOL(noSyncSuppressBadPWDInArrangementWarning,
                     NoSyncSuppressBadPWDInArrangementWarning, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressBadPWDInArrangementWarning", nil, [NSBundle mainBundle], @"Suppress the notification that a saved arrangement has a bad initial working directory.", @"Advanced setting: noSyncSuppressBadPWDInArrangementWarning"));
DEFINE_SETTABLE_BOOL(noSyncNeverAskAboutMouseReportingFrustration, NoSyncNeverAskAboutMouseReportingFrustration, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNeverAskAboutMouseReportingFrustration", nil, [NSBundle mainBundle], @"Suppress the notification asking if you want to disable mouse reporting that is shown after a drag followed by Cmd-C when mouse reporting is on?", @"Advanced setting: noSyncNeverAskAboutMouseReportingFrustration"));
DEFINE_SETTABLE_BOOL(noSyncNeverAskAboutDEC2048Frustration, NoSyncNeverAskAboutDEC2048Frustration, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNeverAskAboutDEC2048Frustration", nil, [NSBundle mainBundle], @"Suppress the notification asking if you want to disable resize reporting", @"Advanced setting: noSyncNeverAskAboutDEC2048Frustration"));
DEFINE_SETTABLE_BOOL(noSyncNeverAskAboutDEC2031Frustration, NoSyncNeverAskAboutDEC2031Frustration, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNeverAskAboutDEC2031Frustration", nil, [NSBundle mainBundle], @"Suppress the notification asking if you want to disable light/dark mode change reporting", @"Advanced setting: noSyncNeverAskAboutDEC2031Frustration. DEC mode 2031 makes the terminal report changes between light and dark color schemes."));
DEFINE_SETTABLE_BOOL(noSyncNeverOfferNaturalTextEditingForOptionArrows, NoSyncNeverOfferNaturalTextEditingForOptionArrows, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncNeverOfferNaturalTextEditingForOptionArrows", nil, [NSBundle mainBundle], @"Suppress the notification offering to load the Natural Text Editing key mappings when a program doesn’t recognize ⌥← or ⌥→", @"Advanced setting: noSyncNeverOfferNaturalTextEditingForOptionArrows. Natural Text Editing is the name of a key mapping preset in Settings."));
DEFINE_SETTABLE_BOOL(noSyncDontWarnAboutTmuxPause, NoSyncDontWarnAboutTmuxPause, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncDontWarnAboutTmuxPause", nil, [NSBundle mainBundle], @"Suppress announcement that tmux will pause a session.", @"Advanced setting: noSyncDontWarnAboutTmuxPause"));
DEFINE_OPTIONAL_BOOL(noSyncClearAllBroadcast, nil, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncClearAllBroadcast", nil, [NSBundle mainBundle], @"Send Clear Session to all broadcasted-to sessions?", @"Advanced setting: noSyncClearAllBroadcast"));
DEFINE_BOOL(noSyncSuppressSendSignal, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncSuppressSendSignal", nil, [NSBundle mainBundle], @"Suppress warning about sending a signal to terminate a job.\nThis is used in the process tree, which you can find the toolbelt or by clicking the Jobs status bar component.", @"Advanced setting: noSyncSuppressSendSignal"));
DEFINE_BOOL(noSyncConfirmRemoveAnnotation, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncConfirmRemoveAnnotation", nil, [NSBundle mainBundle], @"Suppress confirmation to remove annotation?", @"Advanced setting: noSyncConfirmRemoveAnnotation"));
DEFINE_SETTABLE_BOOL(noSyncDisableOpenURL, NoSyncDisableOpenURL, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncDisableOpenURL", nil, [NSBundle mainBundle], @"Disable control sequence to open URLs?", @"Advanced setting: noSyncDisableOpenURL"));
DEFINE_SETTABLE_BOOL(noSyncOpenLinksInApp, NoSyncOpenLinksInApp, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncOpenLinksInApp", nil, [NSBundle mainBundle], @"Open links using the in-app browser?", @"Advanced setting: noSyncOpenLinksInApp"));
DEFINE_SETTABLE_BOOL(noSyncBrowserUpsell, NoSyncBrowserUpsell, NO, SECTION_WARNINGS, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncBrowserUpsell", nil, [NSBundle mainBundle], @"Suppress the browser plugin upsell when clicking links?", @"Advanced setting: noSyncBrowserUpsell"));

#pragma mark Pasteboard

#define SECTION_PASTEBOARD @"Pasteboard"

DEFINE_BOOL(trimWhitespaceOnCopy, YES, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.trimWhitespaceOnCopy", nil, [NSBundle mainBundle], @"Trim whitespace when copying to pasteboard.", @"Advanced setting: trimWhitespaceOnCopy"));
DEFINE_INT(quickPasteBytesPerCall, 667, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.quickPasteBytesPerCall", nil, [NSBundle mainBundle], @"Number of bytes to paste in each chunk when pasting normally.", @"Advanced setting: quickPasteBytesPerCall"));
DEFINE_FLOAT(quickPasteDelayBetweenCalls, 0.01530456, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.quickPasteDelayBetweenCalls", nil, [NSBundle mainBundle], @"Delay in seconds between chunks when pasting normally.", @"Advanced setting: quickPasteDelayBetweenCalls"))
DEFINE_INT(slowPasteBytesPerCall, 16, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.slowPasteBytesPerCall", nil, [NSBundle mainBundle], @"Number of bytes to paste in each chunk when pasting slowly.", @"Advanced setting: slowPasteBytesPerCall"));
DEFINE_FLOAT(slowPasteDelayBetweenCalls, 0.125, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.slowPasteDelayBetweenCalls", nil, [NSBundle mainBundle], @"Delay in seconds between chunks when pasting slowly", @"Advanced setting: slowPasteDelayBetweenCalls"));
DEFINE_BOOL(copyWithStylesByDefault, NO, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.copyWithStylesByDefault", nil, [NSBundle mainBundle], @"Copy to pasteboard on selection includes color and font style.", @"Advanced setting: copyWithStylesByDefault"));
DEFINE_BOOL(copyBackgroundColor, YES, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.copyBackgroundColor", nil, [NSBundle mainBundle], @"Exclude the default background color when text is copied with color and font style?\nWhen off, the default background color will be left unset. Non-default background colors will remain.", @"Advanced setting: copyBackgroundColor"));
DEFINE_INT(pasteHistoryMaxOptions, 20, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pasteHistoryMaxOptions", nil, [NSBundle mainBundle], @"Number of entries to save in Paste History.\n", @"Advanced setting: pasteHistoryMaxOptions"));
DEFINE_STRING(clippingSeparator, @"\\n--\\n", SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.clippingSeparator", nil, [NSBundle mainBundle], @"Separator inserted between multiple clippings when sending or copying them.\n"
              @"The value should use Vim syntax, such as \\n for newline and \\e for escape.", @"Advanced setting: clippingSeparator"));
DEFINE_FLOAT(workgroupAutoSendSubmitDelay, 0.501, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.workgroupAutoSendSubmitDelay", nil, [NSBundle mainBundle], @"Delay in seconds before the Return that submits an auto-sent code review.\n"
             @"When the code-review workgroup toolbar auto-sends review results to the main session, it pastes the results and then sends a Return to submit them. This is how long it waits, after the pasted results finish, before sending that Return. A paste-debouncing TUI (such as Claude Code) processes a paste and a Return that arrive together as one batch, so the Return can be swallowed and the review never submits; the delay makes the Return land in a later read so it submits. The default matches Claude Code’s 500 ms paste-settling window. Set to 0 to send it immediately.", @"Advanced setting: workgroupAutoSendSubmitDelay"));
DEFINE_BOOL(disallowCopyEmptyString, NO, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disallowCopyEmptyString", nil, [NSBundle mainBundle], @"Disallow copying empty string to pasteboard.\nIf enabled, selecting an empty string (or all whitespace if trimming is enabled) will not erase the contents of the pasteboard.", @"Advanced setting: disallowCopyEmptyString"));
DEFINE_BOOL(typingClearsSelection, YES, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.typingClearsSelection", nil, [NSBundle mainBundle], @"Pressing a key will remove the selection.", @"Advanced setting: typingClearsSelection"));
DEFINE_BOOL(pastingClearsSelection, YES, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pastingClearsSelection", nil, [NSBundle mainBundle], @"Pasting text will remove the selection.", @"Advanced setting: pastingClearsSelection"));
DEFINE_SETTABLE_BOOL(promptForPasteWhenNotAtPrompt, PromptForPasteWhenNotAtPrompt, NO, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.promptForPasteWhenNotAtPrompt", nil, [NSBundle mainBundle], @"Warn before pasting when not at shell prompt?", @"Advanced setting: promptForPasteWhenNotAtPrompt"));
DEFINE_BOOL(excludeBackgroundColorsFromCopiedStyle, NO, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.excludeBackgroundColorsFromCopiedStyle", nil, [NSBundle mainBundle], @"Exclude all background colors when text is copied with color and font style?\nThis includes both the default background color and non-default background colors.", @"Advanced setting: excludeBackgroundColorsFromCopiedStyle"));
DEFINE_BOOL(includePasteHistoryInAdvancedPaste, YES, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.includePasteHistoryInAdvancedPaste", nil, [NSBundle mainBundle], @"Include paste history in the advanced paste menu.", @"Advanced setting: includePasteHistoryInAdvancedPaste"));
DEFINE_BOOL(advancedPasteWaitsForPromptByDefault, YES, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.advancedPasteWaitsForPromptByDefault", nil, [NSBundle mainBundle], @"Should Advanced Paste automatically enable “Wait for shell prompt before pasting each line” by default when shell integration is detected?", @"Advanced setting: advancedPasteWaitsForPromptByDefault"))
DEFINE_INT(alwaysWarnBeforePastingOverSize, -1, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.alwaysWarnBeforePastingOverSize", nil, [NSBundle mainBundle], @"When pasting more than this many characters, require confirmation.\nSet to -1 to disable warning.\nCharacters are counted in UTF-16.", @"Advanced setting: alwaysWarnBeforePastingOverSize"));
DEFINE_BOOL(saveToPasteHistoryWhenSecureInputEnabled, NO, SECTION_PASTEBOARD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.saveToPasteHistoryWhenSecureInputEnabled", nil, [NSBundle mainBundle], @"Save to paste history when secure keyboard input is enabled?", @"Advanced setting: saveToPasteHistoryWhenSecureInputEnabled"));

#pragma mark - Tip of the day

#define SECTION_TOTD @"Tip of the Day"

DEFINE_BOOL(noSyncTipsDisabled, NO, SECTION_TOTD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.noSyncTipsDisabled", nil, [NSBundle mainBundle], @"Disable the Tip of the Day?", @"Advanced setting: noSyncTipsDisabled"));
DEFINE_SETTABLE_FLOAT(timeBetweenTips, TimeBetweenTips, 24 * 60 * 60, SECTION_TOTD, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.timeBetweenTips", nil, [NSBundle mainBundle], @"Time between tips (in seconds)", @"Advanced setting: timeBetweenTips"));

#pragma mark - Badge

#define SECTION_BADGE @"Badge"

DEFINE_STRING(badgeFont, @"Helvetica", SECTION_BADGE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.badgeFont", nil, [NSBundle mainBundle], @"Font to use for the badge.", @"Advanced setting: badgeFont"));
DEFINE_BOOL(badgeFontIsBold, YES, SECTION_BADGE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.badgeFontIsBold", nil, [NSBundle mainBundle], @"Should the badge render in bold type?", @"Advanced setting: badgeFontIsBold"));
DEFINE_FLOAT(badgeMaxWidthFraction, 0.5, SECTION_BADGE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.badgeMaxWidthFraction", nil, [NSBundle mainBundle], @"Maximum width of the badge\nAs a fraction of the width of the terminal, between 0 and 1.0. This is the default value if a profile does not have a setting.", @"Advanced setting: badgeMaxWidthFraction"));
DEFINE_FLOAT(badgeMaxHeightFraction, 0.2, SECTION_BADGE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.badgeMaxHeightFraction", nil, [NSBundle mainBundle], @"Maximum height of the badge\nAs a fraction of the height of the terminal, between 0 and 1.0. This is the default value if a profile does not have a setting.", @"Advanced setting: badgeMaxHeightFraction"));
DEFINE_INT(badgeRightMargin, 10, SECTION_BADGE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.badgeRightMargin", nil, [NSBundle mainBundle], @"Default value for right margin for the badge\nHow much space to leave between the right edge of the badge and the right edge of the terminal. Can be overridden by a profile setting. This is the default value if a profile does not have a setting.", @"Advanced setting: badgeRightMargin"));
DEFINE_INT(badgeTopMargin, 10, SECTION_BADGE, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.badgeTopMargin", nil, [NSBundle mainBundle], @"Default value for the top margin for the badge\nHow much space to leave between the top edge of the badge and the top edge of the terminal. Can be overridden by a profile setting. This is the default value if a profile does not have a setting.", @"Advanced setting: badgeTopMargin"));

#pragma mark - Web Browser

#define SECTION_WEB_BROWSER @"Web Browser"

DEFINE_SETTABLE_BOOL(webKitAdblockEnabled, WebKitAdblockEnabled, NO, SECTION_WEB_BROWSER, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.webKitAdblockEnabled", nil, [NSBundle mainBundle], @"Enable ad blocking in the web browser?\nWhen enabled, downloads and applies ad blocking rules from the configured URL.", @"Advanced setting: webKitAdblockEnabled"));
DEFINE_SETTABLE_STRING(adblockListURL, AdblockListURL, @"https://easylist-downloads.adblockplus.org/easylist_content_blocker.json", SECTION_WEB_BROWSER, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.adblockListURL", nil, [NSBundle mainBundle], @"URL for ad blocking filter list\nThis should be a JSON file in WebKit content blocker format. The list is downloaded automatically every 24 hours.", @"Advanced setting: adblockListURL"));
DEFINE_SETTABLE_BOOL(browserProxyEnabled, BrowserProxyEnabled, NO, SECTION_WEB_BROWSER, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.browserProxyEnabled", nil, [NSBundle mainBundle], @"Enable HTTP proxy for web browser?\nWhen enabled, routes all browser traffic through the configured proxy server.", @"Advanced setting: browserProxyEnabled"));
DEFINE_SETTABLE_STRING(browserProxyHost, BrowserProxyHost, @"127.0.0.1", SECTION_WEB_BROWSER, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.browserProxyHost", nil, [NSBundle mainBundle], @"HTTP proxy hostname or IP address\nThe address of the proxy server to use for browser connections.", @"Advanced setting: browserProxyHost"));
DEFINE_SETTABLE_INT(browserProxyPort, BrowserProxyPort, 8118, SECTION_WEB_BROWSER, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.browserProxyPort", nil, [NSBundle mainBundle], @"HTTP proxy port\nThe port number of the proxy server.", @"Advanced setting: browserProxyPort"));
DEFINE_FLOAT(webInstantReplayFrameRate, 60.0, SECTION_WEB_BROWSER, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.webInstantReplayFrameRate", nil, [NSBundle mainBundle], @"Instant replay frame rate for web browser sessions", @"Advanced setting: webInstantReplayFrameRate"));
DEFINE_SETTABLE_STRING(browserPluginPathHint, BrowserPluginPathHint, @"", SECTION_WEB_BROWSER, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.browserPluginPathHint", nil, [NSBundle mainBundle], @"Location of browser plugin if it cannot be auto-detected", @"Advanced setting: browserPluginPathHint"));

#pragma mark - Experimental Features

#define SECTION_EXPERIMENTAL @"Experimental Features"

// Experimental features I'm afraid to turn on right now, but want to in the future:
DEFINE_BOOL(killSessionsOnLogout, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.killSessionsOnLogout", nil, [NSBundle mainBundle], @"Kill sessions on logout.\nA possible fix for issue 4147.", @"Advanced setting: killSessionsOnLogout"));
DEFINE_BOOL(useExperimentalFontMetrics, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useExperimentalFontMetrics", nil, [NSBundle mainBundle], @"Use a more theoretically correct technique to measure line height.\nYou must restart iTerm2 or adjust a session's font size for this change to take effect.", @"Advanced setting: useExperimentalFontMetrics"));
DEFINE_BOOL(fastForegroundJobUpdates, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fastForegroundJobUpdates", nil, [NSBundle mainBundle], @"Enable low-latency updates of the current foreground job", @"Advanced setting: fastForegroundJobUpdates"));

// Experiments currently under test
DEFINE_BOOL(limitSessionsProcessingOutput, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.limitSessionsProcessingOutput.WithPath", nil, [NSBundle mainBundle], @"Limit how many sessions process output at once, as set by “%@”?\nTurn this off if you suspect the limit of causing a problem, such as a session that stops updating. This applies only with the new implementation of session input and output. You must restart iTerm2 for this setting to take effect.", @"Advanced setting: limitSessionsProcessingOutput. The description is shown with the path in place of %@ (iTermSettingsPathReference): %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."));
DEFINE_FLOAT(visibleSessionExecutionWeight, 4, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.visibleSessionExecutionWeight", nil, [NSBundle mainBundle], @"How many times as much processing time a visible session gets as a hidden one when more sessions have output to process than can run at once.\nThis applies only with the new implementation of session input and output. You must restart iTerm2 for this setting to take effect.", @"Advanced setting: visibleSessionExecutionWeight"));
DEFINE_FLOAT(tokenExecutionTimeSlice, 0.005, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tokenExecutionTimeSlice", nil, [NSBundle mainBundle], @"Seconds a session processes output before letting a waiting session take a turn.\nThis applies only with the new implementation of session input and output, when more sessions have output to process than can run at once. You must restart iTerm2 for this setting to take effect.", @"Advanced setting: tokenExecutionTimeSlice"));
DEFINE_BOOL(useTaskIOMonitors, UseTaskIOMonitorsDefault(), SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useTaskIOMonitors", nil, [NSBundle mainBundle], @"Use the new implementation of session input and output, which keeps sessions with heavy output from slowing down typing in other sessions?\nTurn this off if you suspect it of causing a problem. You must restart iTerm2 for this setting to take effect.", @"Advanced setting: useTaskIOMonitors"));
DEFINE_BOOL(tmuxVariableWindowSizesSupported, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.tmuxVariableWindowSizesSupported", nil, [NSBundle mainBundle], @"Allow variable window sizes in tmux integration.\nRequres tmux version 2.9 or later.", @"Advanced setting: tmuxVariableWindowSizesSupported"));
DEFINE_BOOL(aggressiveBaseCharacterDetection, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aggressiveBaseCharacterDetection", nil, [NSBundle mainBundle], @"Detect base unicode characters with lookup table.\nApple's algorithm for segmenting composed characters makes bad choices, such as for Tamil. Enable this to reduce text overlapping.", @"Advanced setting: aggressiveBaseCharacterDetection"));
DEFINE_BOOL(escapeWithQuotes, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.escapeWithQuotes", nil, [NSBundle mainBundle], @"Escape file names with single quotes instead of backslashes.\nThis is intended for users of xonsh, which does not accept backslash escaping.", @"Advanced setting: escapeWithQuotes"));
DEFINE_STRING(fontsForGenerousRounding, @"consolas", SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fontsForGenerousRounding", nil, [NSBundle mainBundle], @"List of fonts to use alternate rounding algorithm for line height calculation.\nThis fixes consolas and emulates Terminal.app’s behavior on macOS 10.15. This is a comma-delimited list of font family substrings.", @"Advanced setting: fontsForGenerousRounding"));

// Experimental features that are mostly dead:
// This causes problems like issue 6052, where repeats cause the IME to swallow subsequent keypresses.
DEFINE_BOOL(experimentalKeyHandling, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.experimentalKeyHandling", nil, [NSBundle mainBundle], @"Improved support for input method editors like AquaSKK.", @"Advanced setting: experimentalKeyHandling"));
DEFINE_BOOL(allowSendingFunctionKeysToCocoa, YES_IF_BETA_ELSE_NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowSendingFunctionKeysToCocoa", nil, [NSBundle mainBundle], @"Allow function keys to be handled by macOS text input system.\nThis supports using function keys with modifiers as compose/dead keys in custom keyboard layouts.", @"Advanced setting: allowSendingFunctionKeysToCocoa"));
// This is just a bad idea because of the latency it adds. It was also maybe related to crashes, but I never did figure it out.
DEFINE_BOOL(disableMetalWhenIdle, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableMetalWhenIdle", nil, [NSBundle mainBundle], @"Disable metal renderer when idle to save CPU utilization?\nRequires Metal renderer", @"Advanced setting: disableMetalWhenIdle"));
DEFINE_BOOL(extendBackgroundColorIntoMargins, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.extendBackgroundColorIntoMargins", nil, [NSBundle mainBundle], @"Extend background color into margins in alternate screen mode?", @"Advanced setting: extendBackgroundColorIntoMargins"));

// Experimental features that have graduated:
DEFINE_BOOL(supportREPCode, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.supportREPCode", nil, [NSBundle mainBundle], @"Enable support for REP (Repeat previous character) escape sequence?", @"Advanced setting: supportREPCode"));
DEFINE_BOOL(proportionalScrollWheelReporting, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.proportionalScrollWheelReporting", nil, [NSBundle mainBundle], @"Report multiple mouse scroll events when scrolling quickly?", @"Advanced setting: proportionalScrollWheelReporting"));
DEFINE_BOOL(useModernScrollWheelAccumulator, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useModernScrollWheelAccumulator", nil, [NSBundle mainBundle], @"Use modern scroll wheel accumulator.\nThis should support wheel mice better and feel more natural.", @"Advanced setting: useModernScrollWheelAccumulator"));
DEFINE_BOOL(resetSGROnPrompt, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.resetSGROnPrompt", nil, [NSBundle mainBundle], @"Reset colors at shell prompt?\nUses shell integration to detect a shell prompt and, if enabled, resets colors to their defaults.", @"Advanced setting: resetSGROnPrompt"));
DEFINE_BOOL(retinaInlineImages, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.retinaInlineImages", nil, [NSBundle mainBundle], @"Show inline images at Retina resolution.", @"Advanced setting: retinaInlineImages"));
DEFINE_BOOL(throttleMetalConcurrentFrames, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.throttleMetalConcurrentFrames", nil, [NSBundle mainBundle], @"Reduce number of frames in flight when GPU can't produce drawables quickly.", @"Advanced setting: throttleMetalConcurrentFrames"));
DEFINE_BOOL(metalSynchronizedDrawing, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.metalSynchronizedDrawing", nil, [NSBundle mainBundle], @"Use synchronized Metal drawable presentation?\nDefers drawable acquisition until rendering completes, presents synchronously with Core Animation, and acquires drawables on the private render queue. May improve frame rates.", @"Advanced setting: metalSynchronizedDrawing"));
DEFINE_BOOL(metalRowOutputCacheEnabled, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.metalRowOutputCacheEnabled", nil, [NSBundle mainBundle], @"Cache per-row GPU build output?\nSkips rebuilding the glyph and color data for rows whose content and configuration have not changed since the last frame. Experimental.", @"Advanced setting: metalRowOutputCacheEnabled"));
DEFINE_BOOL(sshURLsSupportPath, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.sshURLsSupportPath", nil, [NSBundle mainBundle], @"SSH URLs respect the path.\nThey run the command: ssh -t \"cd $$PATH$$; exec \\$SHELL -l\"", @"Advanced setting: sshURLsSupportPath"));
DEFINE_BOOL(useDivorcedProfileToSplit, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useDivorcedProfileToSplit", nil, [NSBundle mainBundle], @"When splitting a pane, use the profile with local modifications, not the backing profile.", @"Advanced setting: useDivorcedProfileToSplit"));
DEFINE_BOOL(synergyModifierRemappingEnabled, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.synergyModifierRemappingEnabled", nil, [NSBundle mainBundle], @"Support modifier remapping for keystrokes originated by Synergy.", @"Advanced setting: synergyModifierRemappingEnabled"));
DEFINE_BOOL(shouldSetLCTerminal, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.shouldSetLCTerminal", nil, [NSBundle mainBundle], @"Set LC_TERMINAL=iTerm2.\nopenssh and mosh pass this to hosts you connect to. It communicates the current terminal emulator. This is useful for enabling terminal emulator-specific features.", @"Advanced setting: shouldSetLCTerminal"));
DEFINE_BOOL(clearBellIconAggressively, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.clearBellIconAggressively", nil, [NSBundle mainBundle], @"Clear bell icon when a session becomes active.\nWhen off, you must type in the session to clear the bell icon.", @"Advanced setting: clearBellIconAggressively"));
DEFINE_BOOL(workAroundNumericKeypadBug, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.workAroundNumericKeypadBug", nil, [NSBundle mainBundle], @"Treat the equals sign on the numeric keypad as a key on the numeric keypad.\nFor mysterious reasons, macOS does not treat this key as belonging to the numeric keypad. Enable this setting to work around the bug.", @"Advanced setting: workAroundNumericKeypadBug"));
DEFINE_BOOL(enableCharacterAccentMenu, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.enableCharacterAccentMenu", nil, [NSBundle mainBundle], @"Enable character accent menu.\nThis disables the ordinary key repeat behavior for press-and-hold. You must restart iTerm2 for this change to take effect.", @"Advanced setting: enableCharacterAccentMenu"));
DEFINE_BOOL(accelerateUploads, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.accelerateUploads", nil, [NSBundle mainBundle], @"Make uploads with it2ul really fast.", @"Advanced setting: accelerateUploads"));
DEFINE_BOOL(multiserver, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.multiserver", nil, [NSBundle mainBundle], @"Enable multi-server daemon.\nA new implementation of session restoration that combines daemon processes.", @"Advanced setting: multiserver"));
DEFINE_BOOL(useRestorableStateController, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useRestorableStateController", nil, [NSBundle mainBundle], @"Enable restorable state controller?\nThis makes window restoration more reliable.", @"Advanced setting: useRestorableStateController"));
DEFINE_BOOL(fixMouseWheel, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fixMouseWheel", nil, [NSBundle mainBundle], @"Mouse wheel always scrolls when scroll bars are visible", @"Advanced setting: fixMouseWheel"));
DEFINE_BOOL(oscColorReport16Bits, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.oscColorReport16Bits", nil, [NSBundle mainBundle], @"Report 16-bit color values to OSC 4 and 10 through 19.\nWorks around a bug in older vim where they could not properly parse 8-bit values.", @"Advanced setting: oscColorReport16Bits"));
DEFINE_BOOL(showLocationsInScrollbar, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showLocationsInScrollbar", nil, [NSBundle mainBundle], @"Show search result and prompt locations in scroll bar.\nChanging this setting will not affect existing sessions until you restart.", @"Advanced setting: showLocationsInScrollbar"));
DEFINE_BOOL(showMarksInScrollbar, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.showMarksInScrollbar", nil, [NSBundle mainBundle], @"Show prompt locations in scroll bar?\nChanging this setting will not affect existing sessions until you restart. You must also enable “Show search result and prompt locations in scroll bar” for this to take effect.", @"Advanced setting: showMarksInScrollbar"));
DEFINE_BOOL(allowTabbarInTitlebarAccessoryBigSur, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.allowTabbarInTitlebarAccessoryBigSur", nil, [NSBundle mainBundle], @"Make the tab bar a titlebar accessory view in Big Sur?", @"Advanced setting: allowTabbarInTitlebarAccessoryBigSur"));
DEFINE_BOOL(storeStateInSqlite, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.storeStateInSqlite", nil, [NSBundle mainBundle], @"Store window restoration state in SQLite", @"Advanced setting: storeStateInSqlite"));
DEFINE_BOOL(useNewContentFormat, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useNewContentFormat", nil, [NSBundle mainBundle], @"Save unlimited amount of window contents.\nThis is going to be slow unless you enable SQLite-based window restoration too.", @"Advanced setting: useNewContentFormat"));
DEFINE_BOOL(vs16Supported, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.vs16Supported", nil, [NSBundle mainBundle], @"Support variation selector 16 making emoji fullwidth in all modes?", @"Advanced setting: vs16Supported"));
DEFINE_BOOL(vs16SupportedInPrimaryScreen, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.vs16SupportedInPrimaryScreen", nil, [NSBundle mainBundle], @"Support variation selector 16 making emoji fullwidth outside of alternate screen mode?", @"Advanced setting: vs16SupportedInPrimaryScreen"));
DEFINE_BOOL(fastTrackpad, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fastTrackpad", nil, [NSBundle mainBundle], @"Trackpad scrolls fast?\nSet to No for legacy scrolling speed.", @"Advanced setting: fastTrackpad"));
DEFINE_BOOL(supportDecsetMetaSendsEscape, YES_IF_BETA_ELSE_NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.supportDecsetMetaSendsEscape", nil, [NSBundle mainBundle], @"Support DECSET 1036?\nThis allows apps in the terminal to control whether the option key sends esc+ or acts like a regular option key.", @"Advanced setting: supportDecsetMetaSendsEscape"));
DEFINE_BOOL(fastTriggerRegexes, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fastTriggerRegexes", nil, [NSBundle mainBundle], @"Fast regular expression evaluation for triggers.\nThis is experimental because it could potentially change how regular expressions are interpreted.", @"Advanced setting: fastTriggerRegexes"));
DEFINE_BOOL(postFakeFlagsChangedEvents, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.postFakeFlagsChangedEvents", nil, [NSBundle mainBundle], @"Post fake flags-changed events when remapping modifiers with an event tap.\nThis is an attempt to work around incompatibilities with AltTab in issue 10220.", @"Advanced setting: postFakeFlagsChangedEvents"));
DEFINE_BOOL(fullWidthFlags, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.fullWidthFlags", nil, [NSBundle mainBundle], @"Lone regional indicators render full-width.\nA complete flag is always two columns, which is the width wcwidth reports for the pair.", @"Advanced setting: fullWidthFlags"));
DEFINE_BOOL(preconvertStringsOnParserThread, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.preconvertStringsOnParserThread", nil, [NSBundle mainBundle], @"Pre-convert non-ASCII strings to screen characters on the parser thread.\nThis exploits parallelism between parsing and screen mutation for better performance.", @"Advanced setting: preconvertStringsOnParserThread"));
DEFINE_BOOL(asyncPreconvertStrings, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.asyncPreconvertStrings", nil, [NSBundle mainBundle], @"Pre-convert long non-ASCII strings on a background queue.\nThis decouples preconversion from the parser thread for better throughput.", @"Advanced setting: asyncPreconvertStrings"));
DEFINE_INT(asyncPreconvertMinStringLength, 128, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.asyncPreconvertMinStringLength", nil, [NSBundle mainBundle], @"Minimum string length (in UTF-16 code units) to dispatch for async pre-conversion.", @"Advanced setting: asyncPreconvertMinStringLength"));
DEFINE_INT(asyncPreconvertMaxOutstandingBytes, 1048576, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.asyncPreconvertMaxOutstandingBytes", nil, [NSBundle mainBundle], @"Maximum bytes of outstanding async pre-conversions.\nWhen this limit is reached, new strings are converted synchronously on the mutation thread.", @"Advanced setting: asyncPreconvertMaxOutstandingBytes"));
DEFINE_BOOL(logNonASCIIStringLengthHistogram, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.logNonASCIIStringLengthHistogram", nil, [NSBundle mainBundle], @"Log a histogram of non-ASCII string lengths periodically.\nUseful for tuning the async pre-conversion minimum string length.", @"Advanced setting: logNonASCIIStringLengthHistogram"));
DEFINE_STRING(aiModernModelPrefixes, @"gpt-", SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aiModernModelPrefixes", nil, [NSBundle mainBundle], @"AI model name substrings that use the modern 'completions' API.\nSubstrings should be space-delimited. This handles OpenRouter-style names like 'openai/gpt-4o'. Note that o1 models use a different API and have hard-coded behavior.", @"Advanced setting: aiModernModelPrefixes"));
DEFINE_STRING(aiProxy, @"", SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aiProxy", nil, [NSBundle mainBundle], @"Host and port for proxy for AI requests.\ni.e., example.com:8080", @"Advanced setting: aiProxy"))
DEFINE_INT(ollamaNumCtx, 0, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.ollamaNumCtx", nil, [NSBundle mainBundle], @"Ollama context window size (num_ctx) for native /api/chat requests.\nOllama defaults num_ctx to a small value (around 4096) regardless of the model, silently truncating long prompts. 0 means size it automatically per request, capped at the model’s context window. A positive value overrides that and is sent verbatim (larger values use more memory).", @"Advanced setting: ollamaNumCtx"))
DEFINE_STRING(ollamaKeepAlive, @"30m", SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.ollamaKeepAlive", nil, [NSBundle mainBundle], @"Ollama keep_alive for native /api/chat requests.\nHow long Ollama keeps the model resident after a request, e.g. 30m, 1h, or 0 to unload immediately. Empty means omit the field and use Ollama’s own default.", @"Advanced setting: ollamaKeepAlive"))
DEFINE_BOOL(addUtilitiesToPATH, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.addUtilitiesToPATH", nil, [NSBundle mainBundle], @"Add path to iTerm2 utilities to $PATH for new sessions?", @"Advanced setting: addUtilitiesToPATH"));
DEFINE_BOOL(autoSearch, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.autoSearch", nil, [NSBundle mainBundle], @"Automatically search for selected text after making a selection?", @"Advanced setting: autoSearch"));
DEFINE_BOOL(smartLoggingWithAutoComposer, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.smartLoggingWithAutoComposer", nil, [NSBundle mainBundle], @"Enable more compact logging when using auto composer?\nThis will avoid logging raw data in your prompt and your interactions with it. Instead, the prompt is logged once in plain text and the command is logged when sent.", @"Advanced setting: smartLoggingWithAutoComposer"));
DEFINE_BOOL(disclaimChildren, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disclaimChildren", nil, [NSBundle mainBundle], @"Disclaim ownership of children.\nBy enabling this, when launching a Cocoa app from a terminal window TCC should attribute ownership to the app, not iTerm2, for permissions. In order for changes to this setting to take effect, you must kill iTermServer. This uses posix_spawn to launch sessions.", @"Advanced setting: disclaimChildren"));
DEFINE_BOOL(usePosixSpawn, YES_IF_BETA_ELSE_NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.usePosixSpawn", nil, [NSBundle mainBundle], @"Use posix_spawn instead of fork and exec to launch sessions?\nThis is a newer launch mechanism that avoids a slow file-descriptor-closing step. It does not change which app macOS attributes permission prompts to; for that see “Disclaim ownership of children.” In order for changes to this setting to take effect, you must kill iTermServer.", @"Advanced setting: usePosixSpawn"));
DEFINE_BOOL(restoreKeyModeAutomaticallyOnHostChange, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.restoreKeyModeAutomaticallyOnHostChange", nil, [NSBundle mainBundle], @"Automatically restore keyboard mode when an ssh session ends?", @"Advanced setting: restoreKeyModeAutomaticallyOnHostChange"));

DEFINE_BOOL(chaseAnchoredScreen, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.chaseAnchoredScreen", nil, [NSBundle mainBundle], @"Aggressively keep windows on the screen they were configured to be on", @"Advanced setting: chaseAnchoredScreen"));
DEFINE_STRING(codeciergeGhostRidingPrompt, @"You operate a terminal emulator for me. My goal is $GOAL. $CONTEXT. Ask clarifying questions as needed and run commands using the execute function when you're ready. When I've reached my goal, remind me to click the End Task button.", SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.codeciergeGhostRidingPrompt", nil, [NSBundle mainBundle], @"Prompt to send to LLM for Codecierge when it is able to execute commands automatically.\n$GOAL and $CONTEXT are replaced with the user-specified goal and info about the running environment, respectively.", @"Advanced setting: codeciergeGhostRidingPrompt"));
DEFINE_INT(codeciergeCommandWarningCount, 10, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.codeciergeCommandWarningCount", nil, [NSBundle mainBundle], @"After this many commands, make codecierge confirm that you intend to keep it enabled.", @"Advanced setting: codeciergeCommandWarningCount"));
DEFINE_STRING(codeciergeRegularPrompt, @"You help a me in a terminal emulator. My goal is $GOAL. $CONTEXT. Start by suggesting a command. Don't overwhelm me with too much information: just go one step at a time. When I've reached my goal, remind me to click the End Task button.", SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.codeciergeRegularPrompt", nil, [NSBundle mainBundle], @"Prompt to send to LLM for Codecierge when it is NOT able to execute commands automatically.\n$GOAL and $CONTEXT are replaced with the user-specified goal and info about the running environment, respectively.", @"Advanced setting: codeciergeRegularPrompt"));
DEFINE_BOOL(generativeAIAllowed, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.generativeAIAllowed", nil, [NSBundle mainBundle], @"Allow the use of large language model APIs?\nThe purpose of this setting is to make it easy for managed environments to disable the use of LLMs. The user defaults key is `GenerativeAIAllowed`.", @"Advanced setting: generativeAIAllowed"));
DEFINE_BOOL(companionPairingAllowed, YES, SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionPairingAllowed", nil, [NSBundle mainBundle], @"Allow pairing a companion iOS device?\nOff by default while this feature is in development. When off, the Companion Device Settings menu item is hidden. Managed environments can also use this to disable the feature. The user defaults key is `CompanionPairingAllowed`.", @"Advanced setting: companionPairingAllowed"));
DEFINE_STRING(companionRelayOrigin, @"https://relay.iterm2.com", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionRelayOrigin", nil, [NSBundle mainBundle], @"Relay origin for companion iOS device pairing.\nMust be a bare https origin (scheme and host, no path), such as https://companion-relay.iterm2.com. The relay is the only transport, so this must be set for pairing to work; forks can point it at their own Worker. Leave empty to disable the relay entirely. The user defaults key is `CompanionRelayOrigin`.", @"Advanced setting: companionRelayOrigin"));
DEFINE_STRING(companionResolverURL, @"https://resolver.iterm2.com/shardmap.json", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionResolverURL", nil, [NSBundle mainBundle], @"Shard-map URL for companion iOS device pairing.\nAn https URL pointing directly at the static shard-map JSON, used to find the relay shard that serves the phone-to-mac connection. It is fetched verbatim (nothing is appended). Leave empty to use direct connections (such as if you run your own relay).", @"Advanced setting: companionResolverURL"));
DEFINE_STRING(llmPlatform, @"OpenAI", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.llmPlatform", nil, [NSBundle mainBundle], @"LLM Platform.\nLegal values are: OpenAI, Azure, Gemini. This determines the format of requests and responses.", @"Advanced setting: llmPlatform"));
DEFINE_STRING(aiModelCatalogURL, @"https://iterm2.com/downloads/ai/manifest.json", SECTION_GENERAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aiModelCatalogURL", nil, [NSBundle mainBundle], @"URL to check for updates to the AI model catalog.\nThe catalog defines the built-in AI models (context window, capabilities, and the recommended model per vendor). iTerm2 periodically downloads a signed newer copy so new models become available without an app update. This happens only when AI features are enabled and you have granted permission; a non-empty URL by itself does not enable checking. Clearing this URL disables checking entirely.", @"Advanced setting: aiModelCatalogURL"));
DEFINE_BOOL(aquaSKKBugfixEnabled, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.aquaSKKBugfixEnabled", nil, [NSBundle mainBundle], @"Enable AquaSKK bugfix?", @"Advanced setting: aquaSKKBugfixEnabled"))
DEFINE_BOOL(channelsEnabled, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.channelsEnabled", nil, [NSBundle mainBundle], @"Enable Channels feature?", @"Advanced setting: channelsEnabled"))
DEFINE_BOOL(rightJustifyRTLLines, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.rightJustifyRTLLines", nil, [NSBundle mainBundle], @"Right-justify lines in paragraphs with base writing direction of right-to-left?\nRequires BOTH “right-to-left text support” and “auto-detect paragraph writing detection” to be enabled.", @"Advanced setting: rightJustifyRTLLines"));
DEFINE_BOOL(detectParagraphDirection, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.detectParagraphDirection", nil, [NSBundle mainBundle], @"Auto-detect paragraph writing direction based on the first strong directional character?\nRequires right-to-left text support to be enabled.", @"Advanced setting: detectParagraphDirection"));
// This defaults to NO, so right-to-left text IS reordered in the alternate
// screen by default. That default came from issue 12131: a Persian user found
// RTL text rendered correctly outside vim but reversed inside it, while macOS
// Terminal reorders in the alternate screen and got both cases right. He
// confirmed that reordering fixed his editor and asked for it on by default.
//
// Pros of reordering (the default): editors and pagers that emit text in logical
// order and rely on the terminal for bidi then display correctly. vim in
// particular hands bidi to the terminal when 'set termbidi' is on, so the
// terminal has to reorder for it to look right; plain vim/nvim, less, and
// similar also benefit. This matches macOS Terminal.
//
// Cons (why this opt-out exists): some full-screen apps position their own text
// with absolute cursor moves and pre-order it for display (certain agent CLIs).
// Reordering it a second time fights their layout. Turning this setting on
// leaves alternate-screen text unreordered for those cases.
DEFINE_BOOL(disableBidiInAlternateScreen, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.disableBidiInAlternateScreen", nil, [NSBundle mainBundle], @"Do not reorder right-to-left text in the alternate screen?\nFull-screen apps (editors and some CLIs) position their own text and may already order it for display, so reordering it again fights their layout. Turn this on to leave alternate-screen text unreordered. Requires right-to-left text support.", @"Advanced setting: disableBidiInAlternateScreen"));
// BDSM (ECMA-48 mode 8) and SCP (Select Character Path), as used by the
// terminal-wg BiDi recommendation. CSI 8 l puts the terminal in explicit mode,
// where the app has laid its text out visually and text it writes is not
// reordered; CSI 8 h returns to implicit mode. CSI 1 SP k / CSI 2 SP k force
// the base direction of reordered lines to left-to-right / right-to-left and
// CSI 0 SP k restores the default. Modeled on WezTerm: terminal-level values
// that each line records as right-to-left text is written to it, rather than
// the spec's per-paragraph propagation. On by default: nothing changes until a
// program sends one of these escapes, and an app author cannot rely on an
// escape that needs a hidden setting. This is the opt-out. Issue 13102.
DEFINE_BOOL(honorBidiSupportModeEscapeSequence, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.honorBidiSupportModeEscapeSequence", nil, [NSBundle mainBundle], @"Let apps control right-to-left reordering with the BDSM and SCP escape sequences?\nSome full-screen apps lay out their own text and are scrambled by reordering. When this is on, text written after CSI 8 l (explicit mode) is left as is, and CSI 8 h (implicit mode, the default) turns reordering back on. CSI 1 SP k and CSI 2 SP k set the base direction of reordered lines to left-to-right or right-to-left, and CSI 0 SP k restores the default. Requires right-to-left text support.", @"Advanced setting: honorBidiSupportModeEscapeSequence"));
DEFINE_SETTABLE_BOOL(useNewSettingsWindow, UseNewSettingsWindow, YES_IF_BETA_ELSE_NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.useNewSettingsWindow", nil, [NSBundle mainBundle], @"Use the new Settings window?\nIt has every page of the classic Settings window, which it can still open for you.", @"Advanced setting: useNewSettingsWindow"));
DEFINE_BOOL(browserProfiles, YES, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.browserProfiles", nil, [NSBundle mainBundle], @"Enable browser-style profiles?\nYou must restart iTerm2 for this to take effect.", @"Advanced setting: browserProfiles"));
DEFINE_BOOL(companionStreamFrameNumbers, NO, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionStreamFrameNumbers", nil, [NSBundle mainBundle], @"Stamp frame numbers into the iTerm2 Buddy live stream?\nDraws a monotonic counter onto each streamed video frame, for debugging the phone’s live session view.", @"Advanced setting: companionStreamFrameNumbers"));
DEFINE_INT(companionStreamMaxLeadMilliseconds, 500, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionStreamMaxLeadMilliseconds", nil, [NSBundle mainBundle], @"iTerm2 Buddy live stream: maximum capture-time lead, in milliseconds.\nThe host stops sending new frames once it is more than this far ahead of the last frame the phone acknowledged, then resumes when the phone catches up. Larger values tolerate more link latency at the cost of a live view that can lag further behind. Only the frame rate is affected; per-frame quality is unchanged.", @"Advanced setting: companionStreamMaxLeadMilliseconds"));
DEFINE_INT(companionStreamMaxQueueDepth, 4, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionStreamMaxQueueDepth", nil, [NSBundle mainBundle], @"iTerm2 Buddy live stream: maximum phone decode-queue depth.\nThe host stops sending new frames once the phone reports more than this many frames queued for decode/display, then resumes as the queue drains. Larger values let more frames pile up on the phone before backing off. Only the frame rate is affected; per-frame quality is unchanged.", @"Advanced setting: companionStreamMaxQueueDepth"));
DEFINE_FLOAT(companionStreamBitrateMultiplier, 1.0, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionStreamBitrateMultiplier", nil, [NSBundle mainBundle], @"iTerm2 Buddy live stream: video bitrate multiplier.\nScales the resolution-derived encoder bitrate. Values above 1 make streamed text sharper at the cost of bandwidth; values below 1 save bandwidth at the cost of sharpness. The result is still clamped to the stream’s minimum and ceiling bitrates.", @"Advanced setting: companionStreamBitrateMultiplier"));
DEFINE_FLOAT(companionWakeupCoalesceInterval, 5.0, SECTION_EXPERIMENTAL, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.companionWakeupCoalesceInterval", nil, [NSBundle mainBundle], @"iTerm2 Buddy push notifications: minimum seconds between wakeup pushes.\nA wakeup push tells the paired phone to fetch every new message and alert at once, so several in quick succession are wasteful and can leave a later one with nothing to show (the generic “Your agent has an update.” placeholder). The host sends the first wakeup immediately, then coalesces any that follow within this interval into a single trailing wakeup. Lower values notify sooner but coalesce less; higher values coalesce bursts more aggressively.", @"Advanced setting: companionWakeupCoalesceInterval"));

#pragma mark - Scripting
#define SECTION_SCRIPTING @"Scripting"

// The runtimes listed in manifest-new.json require macOS 27 or later.
static NSString *iTermDefaultPythonRuntimeDownloadURL(void) {
    if (@available(macOS 27, *)) {
        return @"https://iterm2.com/downloads/pyenv/manifest-new.json";
    }
    return @"https://iterm2.com/downloads/pyenv/manifest.json";
}

DEFINE_STRING(pythonRuntimeDownloadURL, iTermDefaultPythonRuntimeDownloadURL(), SECTION_SCRIPTING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pythonRuntimeDownloadURL", nil, [NSBundle mainBundle], @"URL to check for new versions of the Python scripting runtime.", @"Advanced setting: pythonRuntimeDownloadURL"));
DEFINE_STRING(uvManifestDownloadURL, @"https://iterm2.com/downloads/uv/manifest.json", SECTION_SCRIPTING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.uvManifestDownloadURL", nil, [NSBundle mainBundle], @"URL of the uv download manifest (used when the Python runtime is provisioned with uv).", @"Advanced setting: uvManifestDownloadURL"));
DEFINE_STRING(pythonRuntimeBetaDownloadURL, @"https://iterm2.com/downloads/pyenv/betamanifest.json", SECTION_SCRIPTING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pythonRuntimeBetaDownloadURL", nil, [NSBundle mainBundle], @"URL to check for new Beta versions of the Python scripting runtime.", @"Advanced setting: pythonRuntimeBetaDownloadURL"));
DEFINE_BOOL(laxNilPolicyInInterpolatedStrings, YES, SECTION_SCRIPTING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.laxNilPolicyInInterpolatedStrings", nil, [NSBundle mainBundle], @"Should references to undefined variables in interpolated strings be converted to empty string?\nWhen enabled, an expression in an interpolated string that references an undefined variable will be treated as an empty string. For example, “\\(bogus)”. References to undefined variables as arguments to function calls, such as “\\(f(bogus))”, are still errors.", @"Advanced setting: laxNilPolicyInInterpolatedStrings"));
DEFINE_BOOL(pythonRuntimeUsesUV, YES, SECTION_SCRIPTING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.pythonRuntimeUsesUV", nil, [NSBundle mainBundle], @"Use uv to provision the Python runtime for API scripts?\nWhen enabled, iTerm2 uses uv to download Python and build per-script environments instead of the bundled Python runtime. Scripts already provisioned continue to run regardless of this setting; it only affects creating, importing, and migrating scripts.", @"Advanced setting: pythonRuntimeUsesUV"));
DEFINE_SETTABLE_BOOL(setCookie, SetCookie, NO, SECTION_SCRIPTING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.setCookie", nil, [NSBundle mainBundle], @"Set ITERM2_COOKIE environment variable, allowing Python scripts to be launched without confirmation?\nThis will only affect sessions created after changing this setting.", @"Advanced setting: setCookie"));
DEFINE_SETTABLE_BOOL(setIT2AppPath, SetIT2AppPath, NO, SECTION_SCRIPTING, NSLocalizedStringWithDefaultValue(@"AdvancedSetting.setIT2AppPath", nil, [NSBundle mainBundle], @"Set IT2_APP_PATH environment variable on new sessions, pointing at this iTerm2 build’s app bundle?\nThis disambiguates the AppleScript target when multiple iTerm2 builds with the same bundle identifier are running, so that the “it2” CLI requests its cookie from this iTerm2 instance. Intended for iTerm2 developers. Only affects sessions created after changing this setting.", @"Advanced setting: setIT2AppPath"));

+ (void)migrateAlternateScreenBidiSettingInUserDefaults:(NSUserDefaults *)userDefaults {
    // The alt-screen bidi setting was renamed from alternateScreenBidi (key
    // AlternateScreenBidi, default YES = reorder) to disableBidiInAlternateScreen
    // (key DisableBidiInAlternateScreen, default NO = reorder), inverting polarity
    // with a new UserDefaults key. Without migration a user who explicitly set
    // alternateScreenBidi = NO (reordering OFF) would silently revert to reordering
    // on upgrade, since the new key is absent and defaults to NO (= not disabled).
    // Carry that choice over. Removing the old key makes this a one-time migration.
    id oldValue = [userDefaults objectForKey:@"AlternateScreenBidi"];
    if (oldValue == nil) {
        return;
    }
    // Report the change so a custom settings folder that still holds the old key does not count
    // it as an unsaved edit at quit.
    [iTermUserDefaults migrateKeys:@[ @"AlternateScreenBidi", @"DisableBidiInAlternateScreen" ]
                    inUserDefaults:userDefaults
                             block:^{
        if (![oldValue boolValue] &&
            [userDefaults objectForKey:@"DisableBidiInAlternateScreen"] == nil) {
            [userDefaults setObject:@YES forKey:@"DisableBidiInAlternateScreen"];
        }
        [userDefaults removeObjectForKey:@"AlternateScreenBidi"];
    }];
}

+ (void)migrateDECRQCRASettingInUserDefaults:(NSUserDefaults *)userDefaults {
    // Answering the DECRQCRA announcement used to save the choice under NoSyncDisableDECRQCRA
    // while the setting itself was read from DisableDECRQCRA, so the choice was lost on restart.
    // Both now use DisableDECRQCRA. Carry the saved choice over so it takes effect and the user
    // isn't asked again.
    id oldValue = [userDefaults objectForKey:@"NoSyncDisableDECRQCRA"];
    if (oldValue == nil) {
        return;
    }
    [iTermUserDefaults migrateKeys:@[ @"NoSyncDisableDECRQCRA", @"DisableDECRQCRA" ]
                    inUserDefaults:userDefaults
                             block:^{
        if ([userDefaults objectForKey:@"DisableDECRQCRA"] == nil) {
            [userDefaults setObject:@([oldValue boolValue]) forKey:@"DisableDECRQCRA"];
        }
        [userDefaults removeObjectForKey:@"NoSyncDisableDECRQCRA"];
    }];
}

+ (void)initialize {
    if (self == [iTermAdvancedSettingsModel self]) {
        // Note: the AlternateScreenBidi -> DisableBidiInAlternateScreen migration is
        // run from +[iTermUserDefaults performMigrations], not here. +initialize fires
        // too early (before custom-folder prefs are copied into local defaults) to see
        // a copied-down opt-out.
        static iTermUserDefaultsObserver *observer;
        observer = [[iTermUserDefaultsObserver alloc] init];
        [self enumerateMethods:^(Method method, SEL selector) {
            NSString *name = NSStringFromSelector(selector);
            if ([name hasPrefix:@"load_"]) {
                NSString *(*impl)(id, SEL) = (NSString *(*)(id, SEL))method_getImplementation(method);
                NSString *identifier = impl(self, selector);

                [observer observeKey:identifier block:^{
                    impl(self, selector);
                    [[NSNotificationCenter defaultCenter] postNotificationName:iTermAdvancedSettingsDidChange object:nil];
                }];
            }
        }];
        [self updateSettingsForUnitTestsIfNeeded];
    }
}

+ (void)updateSettingsForUnitTestsIfNeeded {
    if ([NSApp isRunningUnitTests]) {
        iTermAdvancedSettingStore(&sAdvancedSetting_runJobsInServers, @NO);
    }
}

+ (void)loadAdvancedSettingsFromUserDefaults {
    [self enumerateMethods:^(Method method, SEL selector) {
        NSString *name = NSStringFromSelector(selector);
        if ([name hasPrefix:@"load_"]) {
            NSString *(*impl)(id, SEL) = (NSString *(*)(id, SEL))method_getImplementation(method);
            impl(self, selector);
        }
    }];
    [self updateSettingsForUnitTestsIfNeeded];
}

@end
