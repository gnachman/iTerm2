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
@property(nonatomic, copy, null_unspecified) NSString *characters;
@property(nonatomic, copy, null_unspecified) NSString *charactersIgnoringModifiers;
@property(nonatomic, readonly) BOOL smellsAccidental;
@property(nonatomic, readonly, null_unspecified) iTermKeystroke *keystroke;

// Suitable for display.
@property(nonatomic, readonly, null_unspecified) NSString *stringValue;

// Uniquely describes the shortcut for testing with equality against other kinds of hotkeys (e.g.,
// modifier double-presses) and excludes irrelevant info (like characters with modifiers).
@property(nonatomic, readonly, null_unspecified) iTermHotKeyDescriptor *descriptor;

// Is this shortcut assigned? If not, it "empty" and can't be used.
@property(nonatomic, readonly) BOOL isAssigned;

// A complete serialization.
@property(nonatomic, readonly, null_unspecified) NSDictionary *dictionaryValue;

// Takes a dictionary like the one produced by -[iTermShortcut dictionaryValue].
+ (null_unspecified instancetype)shortcutWithDictionary:(null_unspecified NSDictionary *)dictionary;

// Returns assigned shortcuts for a profile.
+ (null_unspecified NSArray<iTermShortcut *> *)shortcutsForProfile:(null_unspecified Profile *)profile;

// Returns the shortcut for a keydown event.
+ (null_unspecified instancetype)shortcutWithEvent:(null_unspecified NSEvent *)event;

+ (null_unspecified instancetype)shortcutWithEvent:(null_unspecified NSEvent *)event leaderAllowed:(BOOL)leaderAllowed;

+ (null_unspecified NSString *)shortStringForDictionary:(null_unspecified NSDictionary *)dict;
+ (null_unspecified NSDictionary *)dictionaryForShortString:(null_unspecified NSString *)string;

- (null_unspecified instancetype)initWithKeyCode:(NSUInteger)code
                     hasKeyCode:(BOOL)hasKeyCode
                      modifiers:(NSEventModifierFlags)modifiers
                     characters:(null_unspecified NSString *)characters
    charactersIgnoringModifiers:(null_unspecified NSString *)charactersIgnoringModifiers NS_DESIGNATED_INITIALIZER;

// Change in place from a KeyDown event.
- (void)setFromEvent:(null_unspecified NSEvent *)event;

// Does the event match this shortcut?
- (BOOL)eventIsShortcutPress:(null_unspecified NSEvent *)event;

- (BOOL)isEqualToShortcut:(null_unspecified iTermShortcut *)object;

@end

NS_ASSUME_NONNULL_END
