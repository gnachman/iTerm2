//
//  iTermHotkeyPreferencesModel.h
//  iTerm2
//
//  Created by George Nachman on 7/7/16.
//
//

#import <Foundation/Foundation.h>
#import "iTermShortcut.h"

NS_ASSUME_NONNULL_BEGIN

@interface iTermHotkeyPreferencesModel : NSObject

@property(nonatomic, strong, nullable) iTermShortcut *primaryShortcut;

@property(nonatomic, assign) BOOL hasModifierActivation;
@property(nonatomic, assign) iTermHotKeyModifierActivation modifierActivation;

@property(nonatomic, assign) BOOL autoHide;
@property(nonatomic, assign) BOOL showAutoHiddenWindowOnAppActivation;
@property(nonatomic, assign) BOOL animate;
@property(nonatomic, assign) BOOL floats;
@property(nonatomic, strong, nullable) NSArray<iTermShortcut *> *alternateShortcuts;
@property(nonatomic, strong, nullable) NSArray<NSDictionary *> *alternateShortcutDictionaries;

// Radio buttons
@property(nonatomic, assign) iTermHotKeyDockPreference dockPreference;


@property(nonatomic, readonly) BOOL hotKeyAssigned;
@property(nonatomic, readonly) NSDictionary<NSString *, id> *dictionaryValue;

@end

NS_ASSUME_NONNULL_END
