#import <Cocoa/Cocoa.h>

#import "ITAddressBookMgr.h"
#import "iTermHotkeyPreferencesModel.h"
#import "iTermShortcut.h"
#import "NSDictionary+iTerm.h"


@interface iTermHotkeyPreferencesWindowController : NSWindowController

// Assign to this before using it. UI will be updated on assignment. Model will be updated when
// the user interacts with the UI.
@property(nonatomic, retain) iTermHotkeyPreferencesModel *model;
@property(nonatomic, copy) NSArray<iTermHotKeyDescriptor *> *descriptorsInUseByOtherProfiles;

- (void)setExplanation:(NSString *)explanation;

// Shows the Additional Hotkeys panel as a sheet on `window`. When it closes, the model's
// alternateShortcuts are what was entered and `completion` runs.
- (void)editAdditionalHotKeysInWindow:(NSWindow *)window completion:(void (^)(void))completion;

@end
