//
//  iTermProfilePreferencesBaseViewController.m
//  iTerm
//
//  Created by George Nachman on 4/10/14.
//
//

#import "iTermProfilePreferencesBaseViewController.h"

#import "DebugLogging.h"
#import "ITAddressBookMgr.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermProfilePreferences.h"
#import "NSObject+iTerm.h"

@implementation iTermProfilePreferencesBaseViewController {
    // Infos whose shouldBeEnabled depends on profile settings.
    NSHashTable<PreferenceInfo *> *_infosDependingOnProfile;
    id _profileDidChangeObserver;
}

- (void)dealloc {
    if (_profileDidChangeObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_profileDidChangeObserver];
    }
}

- (void)updateEnabledStateOfInfoWhenProfileChanges:(PreferenceInfo *)info {
    if (!_infosDependingOnProfile) {
        _infosDependingOnProfile = [NSHashTable weakObjectsHashTable];
        __weak __typeof(self) weakSelf = self;
        _profileDidChangeObserver =
            [[NSNotificationCenter defaultCenter] addObserverForName:iTermProfileDidChange
                                                              object:nil
                                                               queue:nil
                                                          usingBlock:^(NSNotification *notification) {
            [weakSelf profileDidChange:notification];
        }];
    }
    [_infosDependingOnProfile addObject:info];
}

// Watches whichever profile is selected now. (This used to observe the guid of the profile that
// was selected when the pane loaded, or none, depending on the order the nib woke its objects in.)
// Dynamic profile reloads post one notification per profile, so this gets the selected guid
// without searching the model (which would make a reload quadratic in the number of profiles).
- (void)profileDidChange:(NSNotification *)notification {
    NSString *guid = [self.delegate profilePreferencesCurrentProfileGuid];
    if (!guid || ![notification.object isEqual:guid]) {
        DLog(@"%@: ignore change to profile %@; selected is %@", self.class, notification.object, guid);
        return;
    }
    for (PreferenceInfo *info in _infosDependingOnProfile) {
        [self updateEnabledStateForInfo:info];
    }
}

- (void)setObjectsFromDictionary:(NSDictionary *)dictionary {
    [self setObjectsFromDictionary:dictionary removingKeys:@[]];
}

- (void)setObjectsFromDictionary:(NSDictionary *)dictionary removingKeys:(NSArray<NSString *> *)keysToRemove {
    for (NSString *key in [dictionary.allKeys arrayByAddingObjectsFromArray:keysToRemove]) {
        [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setObjectsFromDictionary:dictionary
                                         removingKeys:keysToRemove
                                            inProfile:profile
                                                model:model];
}

- (NSObject *)objectForKey:(NSString *)key {
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences objectForKey:key inProfile:profile];
}

- (void)setObject:(NSObject *)value forKey:(NSString *)key {
    [self setObject:value forKey:key withSideEffects:YES];
}

- (void)setObject:(NSObject *)value forKey:(NSString *)key withSideEffects:(BOOL)sideEffects {
    if (sideEffects) {
        [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setObject:value forKey:key inProfile:profile model:model withSideEffects:sideEffects];
}

- (BOOL)boolForKey:(NSString *)key {
    if ([self keyHasSyntheticGetter:key]) {
        return [[self syntheticObjectForKey:key] boolValue];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences boolForKey:key inProfile:profile];
}

- (void)setBool:(BOOL)value forKey:(NSString *)key {
    if ([self keyHasSyntheticSetter:key]) {
        [self setSyntheticValue:@(value) forKey:key];
        return;
    }
    [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setBool:value forKey:key inProfile:profile model:model];
}

- (int)intForKey:(NSString *)key {
    if ([self keyHasSyntheticGetter:key]) {
        return [[self syntheticObjectForKey:key] intValue];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences intForKey:key inProfile:profile];
}

- (void)setInt:(int)value forKey:(NSString *)key {
    if ([self keyHasSyntheticSetter:key]) {
        [self setSyntheticValue:@(value) forKey:key];
        return;
    }
    [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setInt:value forKey:key inProfile:profile model:model];
}

- (NSInteger)integerForKey:(NSString *)key {
    if ([self keyHasSyntheticGetter:key]) {
        return [[self syntheticObjectForKey:key] integerValue];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences integerForKey:key inProfile:profile];
}

- (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    if ([self keyHasSyntheticSetter:key]) {
        [self setSyntheticValue:@(value) forKey:key];
        return;
    }
    [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setInteger:value forKey:key inProfile:profile model:model];
}

- (NSUInteger)unsignedIntegerForKey:(NSString *)key {
    if ([self keyHasSyntheticGetter:key]) {
        return [[self syntheticObjectForKey:key] unsignedIntegerValue];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences unsignedIntegerForKey:key inProfile:profile];
}

- (void)setUnsignedInteger:(NSUInteger)value forKey:(NSString *)key {
    if ([self keyHasSyntheticSetter:key]) {
        [self setSyntheticValue:@(value) forKey:key];
        return;
    }
    [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setUnsignedInteger:value forKey:key inProfile:profile model:model];
}

- (double)floatForKey:(NSString *)key {
    if ([self keyHasSyntheticGetter:key]) {
        return [[self syntheticObjectForKey:key] doubleValue];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences floatForKey:key inProfile:profile];
}

- (void)setFloat:(double)value forKey:(NSString *)key {
    if ([self keyHasSyntheticSetter:key]) {
        [self setSyntheticValue:@(value) forKey:key];
        return;
    }
    [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setFloat:value forKey:key inProfile:profile model:model];
}

- (double)doubleForKey:(NSString *)key {
    if ([self keyHasSyntheticGetter:key]) {
        return [[self syntheticObjectForKey:key] doubleValue];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences doubleForKey:key inProfile:profile];
}

- (void)setDouble:(double)value forKey:(NSString *)key {
    if ([self keyHasSyntheticSetter:key]) {
        [self setSyntheticValue:@(value) forKey:key];
        return;
    }
    [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setDouble:value forKey:key inProfile:profile model:model];
}

- (NSString *)stringForKey:(NSString *)key {
    if ([self keyHasSyntheticGetter:key]) {
        return [self syntheticObjectForKey:key];
    }
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences stringForKey:key inProfile:profile];
}

- (void)setString:(NSString *)value forKey:(NSString *)key {
    DLog(@"setString:%@ forKey:%@", value,key);
    if ([self keyHasSyntheticSetter:key]) {
        [self setSyntheticValue:value forKey:key];
        return;
    }
    [self.delegate profilePreferencesViewController:self willSetObjectWithKey:key];
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    ProfileModel *model = [_delegate profilePreferencesCurrentModel];
    [iTermProfilePreferences setString:value forKey:key inProfile:profile model:model];
}

- (PreferenceInfo *)defineControl:(NSControl *)control
                              key:(NSString *)key
                      relatedView:(NSView *)relatedView
                             type:(PreferenceInfoType)type {
    assert(self.delegate);
    return [super defineControl:control key:key relatedView:relatedView type:type];
}

- (PreferenceInfo *)defineControl:(NSControl *)control
                              key:(NSString *)key
                      displayName:(NSString *)displayName // for search
                             type:(PreferenceInfoType)type {
    assert(self.delegate);
    return [super defineControl:control key:key displayName:displayName type:type];
}

- (PreferenceInfo *)defineUnsearchableControl:(NSControl *)control
                                          key:(NSString *)key
                                         type:(PreferenceInfoType)type {
    assert(self.delegate);
    return [super defineUnsearchableControl:control key:key type:type];
}

// Define a control with a custom settingChanged and update handler. If they're both not null then
// the default value is not type checked.
- (PreferenceInfo *)defineControl:(NSControl *)control
                              key:(NSString *)key
                      relatedView:(NSView *)relatedView
                             type:(PreferenceInfoType)type
                   settingChanged:(void (^)(id))settingChanged
                           update:(BOOL (^)(void))update {
    assert(self.delegate);
    return [super defineControl:control key:key relatedView:relatedView type:type settingChanged:settingChanged update:update];
}

- (PreferenceInfo *)defineControl:(NSControl *)control
                              key:(NSString *)key
                      displayName:(NSString *)displayName // for search
                             type:(PreferenceInfoType)type
                   settingChanged:(void (^)(id))settingChanged
                           update:(BOOL (^)(void))update {
    assert(self.delegate);
    return [super defineControl:control key:key displayName:displayName type:type settingChanged:settingChanged update:update];
}

- (PreferenceInfo *)defineControl:(NSControl *)control
                              key:(NSString *)key
                      relatedView:(NSView *)relatedView
                      displayName:(NSString *)forceDisplayName
                             type:(PreferenceInfoType)type
                   settingChanged:(void (^)(id))settingChanged
                           update:(BOOL (^)(void))update
                       searchable:(BOOL)searchable {
    ITAssertWithMessage(self.delegate != nil, @"No delegate for control %@ with key %@", control, key);
    return [super defineControl:control key:key relatedView:relatedView displayName:forceDisplayName type:type settingChanged:settingChanged update:update searchable:searchable];
}

- (BOOL)shouldUpdateOtherPanels {
    return [self.delegate profilePreferencesCurrentModel] == [ProfileModel sharedInstance];
}

- (BOOL)keyHasDefaultValue:(NSString *)key {
    return [iTermProfilePreferences keyHasDefaultValue:key];
}

- (BOOL)defaultValueForKey:(NSString *)key isCompatibleWithType:(PreferenceInfoType)type {
    return [iTermProfilePreferences defaultValueForKey:key isCompatibleWithType:type];
}

- (id)defaultValueForKey:(NSString *)key {
    return [iTermProfilePreferences defaultObjectForKey:key];
}

- (BOOL)valueOfKeyEqualsDefaultValue:(NSString *)key {
    static NSDictionary *presetsDict;
    static dispatch_once_t onceToken;
    // See discussion in issue 11998 for why I do this.
    dispatch_once(&onceToken, ^{
        NSString *plistFile = [[NSBundle bundleForClass:[self class]]
                                        pathForResource:@"DefaultBookmark"
                                                 ofType:@"plist"];
        presetsDict = [NSDictionary dictionaryWithContentsOfFile:plistFile];
    });
    id defaultValue = presetsDict[key] ?: [iTermProfilePreferences defaultObjectForKey:key];
    return [NSObject object:defaultValue isNullablyEqualToObject:[self objectForKey:key] epsilon:0.001];
}

- (BOOL)valueIsExplicitlySetForKey:(NSString *)key {
    Profile *profile = [_delegate profilePreferencesCurrentProfile];
    return [iTermProfilePreferences valueIsExplicitlySetForKey:key inProfile:profile];
}

- (void)willReloadProfile {
}

- (void)updateBrowserSpecific {
}

- (ProfileType)profileType {
    if ([[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue]) {
        return ProfileTypeBrowser;
    } else {
        return ProfileTypeTerminal;
    }
}

- (void)reloadProfile {
    for (NSControl *control in self.keyMap) {
        PreferenceInfo *info = [self infoForControl:control];
        [self updateValueForInfo:info];
    }
    // Controls enabled by other settings must reflect the newly selected profile.
    [self updateEnabledState];
}

- (NSView *)searchableViewControllerRevealItemForDocument:(iTermPreferencesSearchDocument *)document
                                                 forQuery:(NSString *)query
                                            willChangeTab:(BOOL *)willChangeTab {
    const BOOL didChange = [self.delegate profilePreferencesRevealViewController:self];
    NSView *view = [super searchableViewControllerRevealItemForDocument:document
                                                               forQuery:query
                                                          willChangeTab:willChangeTab];

    [self scrollViewToVisible:view];

    *willChangeTab = didChange;
    return view;
}

- (void)scrollViewToVisible:(NSView *)view {
    if (!view.enclosingScrollView) {
        return;
    }

    // Find the outermost scroll view
    NSView *temp = view;
    NSScrollView *outermostScrollview = nil;
    while (temp.enclosingScrollView) {
        outermostScrollview = temp.enclosingScrollView;
        temp = outermostScrollview;
    }

    // Decide whether we're scrolling view or its enclosing scrollview to visible. This happens when
    // view is a tableview.
    NSView *viewToScroll;
    if (view.enclosingScrollView == outermostScrollview) {
        viewToScroll = view;
    } else {
        viewToScroll = view.enclosingScrollView;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [viewToScroll scrollRectToVisible:viewToScroll.bounds];
    });

}

- (ProfileModel *)profileModel {
    return [_delegate profilePreferencesCurrentModel];
}

- (void)didDefineControl:(NSView *)control key:(NSString *)key {
    [super didDefineControl:control key:key];

    if ([control conformsToProtocol:@protocol(iTermExpressionBindableView)]) {
        NSDictionary *bindings = [NSDictionary castFrom:[self objectForKey:KEY_BINDINGS]];
        id<iTermExpressionBindableView> bindableView = (id<iTermExpressionBindableView>)control;
        bindableView.typeHelp = [iTermProfilePreferences typeHelpForKey:key];
        NSString *amendedKey = [self amendedKey:key];
        bindableView.expression = [iTermProfilePreferences expressionForBindingValue:bindings[amendedKey]];

        __weak __typeof(self) weakSelf = self;
        bindableView.bindingDidChange = ^(NSString *newBinding) {
            [weakSelf setBinding:newBinding forKey:key];
        };
    }
}

- (void)setBinding:(NSString *)newBinding forKey:(NSString *)key {
    NSDictionary *bindings = [NSDictionary castFrom:[self objectForKey:KEY_BINDINGS]] ?: @{};
    // A palette (i:N) binding spans all three color variants (base/Light/Dark). If
    // the user authors a binding for one variant here, drop the palette-owned
    // siblings for the same base key, or they would be orphaned: still firing their
    // observer and, unlike the edited variant, silently dropped by a later concrete
    // write. Only palette-owned entries are removed; user-authored siblings stay.
    if ([iTermProfilePreferences keyIsColor:key]) {
        bindings = [iTermProfilePreferences bindings:bindings
                 byRemovingPaletteBindingsForBaseKey:[iTermProfilePreferences baseColorKeyForKey:key]];
    }
    NSMutableDictionary *dict = [bindings mutableCopy];
    NSString *amendedKey = [self amendedKey:key];
    if (newBinding) {
        dict[amendedKey] = newBinding;
    } else {
        [dict removeObjectForKey:amendedKey];
    }
    [self setObject:dict forKey:KEY_BINDINGS];
}

@end
