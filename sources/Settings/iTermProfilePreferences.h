//
//  iTermProfilePreferences.h
//  iTerm
//
//  Created by George Nachman on 4/10/14.
//
//

#import <Foundation/Foundation.h>
#import "PreferenceInfo.h"
#import "ProfileModel.h"

NS_ASSUME_NONNULL_BEGIN

// Values for KEY_CUSTOM_DIRECTORY
extern NSString *const kProfilePreferenceInitialDirectoryCustomValue;
extern NSString *const kProfilePreferenceInitialDirectoryHomeValue;
extern NSString *const kProfilePreferenceInitialDirectoryRecycleValue;
extern NSString *const kProfilePreferenceInitialDirectoryAdvancedValue;

@interface iTermProfilePreferences : NSObject

+ (NSArray<NSString *> *)allKeys;
+ (BOOL)valueIsLegal:(id)value forKey:(NSString *)key;
// Maps each key whose value type is known to a block that says whether a value is legal for it.
// valueIsLegal:forKey: is NO for every key missing from this dictionary.
+ (NSDictionary<NSString *, BOOL (^)(id)> *)validationBlocks;
+ (id _Nullable)defaultObjectForKey:(NSString *)key;
+ (NSDictionary *)defaultValueMap;
// Keys whose value is computed from a profile (with a legacy default, for example), mapped to the
// blocks that compute them. Some of these keys have no entry in defaultValueMap.
+ (NSDictionary *)computedObjectDictionary;

+ (void)commitModel:(ProfileModel *)model;

// Sets a bunch of values at once (just one notification posted).
+ (void)setObjectsFromDictionary:(NSDictionary *)dictionary
                       inProfile:(Profile *)profile
                           model:(ProfileModel *)model;

// Also removes keys, so they go back to their defaults.
+ (void)setObjectsFromDictionary:(NSDictionary *)dictionary
                    removingKeys:(NSArray<NSString *> *)keysToRemove
                       inProfile:(Profile *)profile
                           model:(ProfileModel *)model;

+ (BOOL)boolForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setBool:(BOOL)value
         forKey:(NSString *)key
      inProfile:(Profile *)profile
          model:(ProfileModel *)model;

+ (int)intForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setInt:(int)value
        forKey:(NSString *)key
     inProfile:(Profile *)profile
         model:(ProfileModel *)model;

+ (NSInteger)integerForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setInteger:(NSInteger)value
            forKey:(NSString *)key
         inProfile:(Profile *)profile
             model:(ProfileModel *)model;

+ (NSUInteger)unsignedIntegerForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setUnsignedInteger:(NSUInteger)value
        forKey:(NSString *)key
     inProfile:(Profile *)profile
         model:(ProfileModel *)model;

+ (double)floatForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setFloat:(double)value
          forKey:(NSString *)key
       inProfile:(Profile *)profile
           model:(ProfileModel *)model;

+ (double)doubleForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setDouble:(double)value
           forKey:(NSString *)key
        inProfile:(Profile *)profile
            model:(ProfileModel *)model;

+ (NSString * _Nullable)stringForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setString:(NSString *)value
           forKey:(NSString *)key
        inProfile:(Profile *)profile
            model:(ProfileModel *)model;

+ (id _Nullable)objectForKey:(NSString *)key inProfile:(nullable Profile *)profile;
+ (void)setObject:(id)object
           forKey:(NSString *)key
        inProfile:(Profile *)profile
            model:(ProfileModel *)model;

+ (void)setObject:(id)object
           forKey:(NSString *)key
        inProfile:(Profile *)profile
            model:(ProfileModel *)model
  withSideEffects:(BOOL)withSideEffects;

// This is used for ensuring that all controls have default values.
+ (BOOL)keyHasDefaultValue:(NSString *)key;
+ (BOOL)defaultValueForKey:(NSString *)key isCompatibleWithType:(PreferenceInfoType)type;

// Returns nil if the value is nil, the key is bogus, or it could not be json encoded for some reason.
+ (NSString * _Nullable)jsonEncodedValueForKey:(NSString *)key inProfile:(Profile *)profile;
+ (NSArray<NSString *> *)nonDeprecatedKeys;

+ (NSFont * _Nullable)fontForKey:(NSString *)key
                       inProfile:(Profile *)profile
                ligaturesEnabled:(BOOL)ligaturesEnabled;
+ (id _Nullable)objectForColorKey:(NSString *)key
                             dark:(BOOL)dark
                          profile:(Profile *)profile;
+ (NSColor * _Nullable)colorForKey:(NSString *)key
                              dark:(BOOL)dark
                           profile:(Profile *)profile;
+ (id _Nullable)objectForTabColorKey:(NSString *)key
                                dark:(BOOL)dark
                             profile:(Profile *)profile;
+ (NSColor * _Nullable)colorForTabColorKey:(NSString *)key
                                      dark:(BOOL)dark
                                   profile:(Profile *)profile;
+ (BOOL)boolForColorKey:(NSString *)baseKey
                   dark:(BOOL)dark
                profile:(Profile *)profile;
+ (BOOL)boolForTabColorKey:(NSString *)baseKey
                      dark:(BOOL)dark
                   profile:(Profile *)profile;
+ (double)floatForColorKey:(NSString *)baseKey
                      dark:(BOOL)dark
                   profile:(Profile *)profile;
+ (NSString *)amendedColorKey:(NSString *)baseKey
                         dark:(BOOL)dark
                      profile:(Profile *)profile;

+ (NSString * _Nullable)descriptionForKey:(NSString *)key;
+ (id _Nullable)plistValueFromBoundVariableValue:(id)value forKey:(NSString *)key;
+ (NSString * _Nullable)typeHelpForKey:(NSString *)key;

// The single source of truth for which color settings render with alpha. Accepts
// a base key or a Light/Dark-amended key. Only these colors decode an alpha
// component; every other color stays opaque.
+ (BOOL)colorKeyHonorsAlpha:(NSString *)key;

// YES if key is a color setting (base or Light/Dark-amended). Used to scope
// color-only logic like clearing an i:N binding to actual color keys.
+ (BOOL)keyIsColor:(NSString *)key;

// The base color key (strips a trailing (Light)/(Dark) suffix if present).
+ (NSString *)baseColorKeyForKey:(NSString *)key;

// A base color key plus its Light and Dark variants. Single source for the
// base/Light/Dark triple used when writing or clearing all appearance variants.
+ (NSArray<NSString *> *)colorVariantKeysForBaseKey:(NSString *)baseKey;

// KEY_BINDINGS values. A value is either a plain expression string (user-authored)
// or a dictionary carrying the expression plus an owner tag. These let callers
// read the expression uniformly and identify feature-owned (palette) bindings
// without inspecting the expression text.
+ (NSString * _Nullable)expressionForBindingValue:(nullable id)value;
+ (BOOL)bindingValueIsPaletteOwned:(nullable id)value;
+ (id)paletteBindingValueWithExpression:(NSString *)expression;

// Returns bindings with palette-owned entries removed for the base/Light/Dark
// variants of baseKey. Returns the same object (by identity) if nothing changed.
// Single home for the "drop the i:N binding for this color" rule.
+ (NSDictionary *)bindings:(NSDictionary *)bindings
    byRemovingPaletteBindingsForBaseKey:(NSString *)baseKey;
+ (BOOL)valueIsExplicitlySetForKey:(NSString *)key inProfile:(nullable Profile *)profile;

@end

// profile is nil while a PTYSession is created, before -setProfile: runs
// (-[PTYSession updateConfigurationFields] from -initSynthetic:). It is only
// passed to +boolForKey:inProfile:, which accepts nil.
NSString *iTermAmendedColorKey(NSString *baseKey, Profile * _Nullable profile, BOOL dark);
NSString *iTermAmendedColorKey2(NSString *baseKey, BOOL separate, BOOL dark);

NS_ASSUME_NONNULL_END
