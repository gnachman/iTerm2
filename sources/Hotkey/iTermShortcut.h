//
//  iTermShortcut.h
//  iTerm2
//
//  Created by George Nachman on 6/27/16.
//
//

#import <Cocoa/Cocoa.h>
#import "NSDictionary+iTerm.h"
#import "ProfileModel.h"

@class iTermKeystroke;

NS_ASSUME_NONNULL_BEGIN

extern const NSEventModifierFlags kHotKeyModifierMask;
extern CGFloat kShortcutPreferredHeight;

// Describes a keyboard shortcut for opening a hotkey window.
@interface iTermShortcut : NSObject<NSCopying>
@property(nonatomic, assign) NSUInteger keyCode;
@property(nonatomic, assign) BOOL hasKeyCode;
@property(nonatomic, assign) NSEventModifierFlags modifiers;
@property(nonatomic, copy, nullable) NSString *characters;
@property(nonatomic, copy, nullable) NSString *charactersIgnoringModifiers;
@property(nonatomic, readonly) BOOL smellsAccidental;
@property(nonatomic, readonly, nullable) iTermKeystroke *keystroke;

// Suitable for display.
@property(nonatomic, readonly, nullable) NSString *stringValue;

// Uniquely describes the shortcut for testing with equality against other kinds of hotkeys (e.g.,
// modifier double-presses) and excludes irrelevant info (like characters with modifiers).
@property(nonatomic, readonly, nullable) iTermHotKeyDescriptor *descriptor;

// Is this shortcut assigned? If not, it "empty" and can't be used.
@property(nonatomic, readonly) BOOL isAssigned;

// A complete serialization.
@property(nonatomic, readonly) NSDictionary *dictionaryValue;

// Takes a dictionary like the one produced by -[iTermShortcut dictionaryValue].
+ (nullable instancetype)shortcutWithDictionary:(nullable NSDictionary *)dictionary;

// Returns assigned shortcuts for a profile.
+ (nullable NSArray<iTermShortcut *> *)shortcutsForProfile:(nullable Profile *)profile;

// Returns the shortcut for a keydown event.
+ (instancetype)shortcutWithEvent:(nullable NSEvent *)event;

+ (instancetype)shortcutWithEvent:(nullable NSEvent *)event leaderAllowed:(BOOL)leaderAllowed;

+ (NSString *)shortStringForDictionary:(nullable NSDictionary *)dict;
+ (nullable NSDictionary *)dictionaryForShortString:(nullable NSString *)string;

- (instancetype)initWithKeyCode:(NSUInteger)code
                     hasKeyCode:(BOOL)hasKeyCode
                      modifiers:(NSEventModifierFlags)modifiers
                     characters:(nullable NSString *)characters
    charactersIgnoringModifiers:(nullable NSString *)charactersIgnoringModifiers NS_DESIGNATED_INITIALIZER;

// Change in place from a KeyDown event.
- (void)setFromEvent:(nullable NSEvent *)event;

// Does the event match this shortcut?
- (BOOL)eventIsShortcutPress:(nullable NSEvent *)event;

- (BOOL)isEqualToShortcut:(nullable iTermShortcut *)object;

@end

NS_ASSUME_NONNULL_END
