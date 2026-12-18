//
//  ProfilePreferencesViewController.h
//  iTerm
//
//  Created by George Nachman on 4/8/14.
//
//

#import "iTermPreferencesBaseViewController.h"
#import "ProfileModel.h"

@class iTermProfilePreferencesBaseViewController;
@protocol iTermSessionScope;
@class iTermVariableScope;
@class BulkCopyProfilePreferencesWindowController;
@class ProfileModel;

// Posted when the name field ends editing in the "get info" dialog. The object is the guid of the
// profile that may have changed.
extern NSString *const kProfileSessionNameDidEndEditing;

// Posted when a session hotkey is changed through Edit Session
extern NSString *const kProfileSessionHotkeyDidChange;

@protocol ProfilePreferencesViewControllerDelegate <NSObject>

- (ProfileModel *)profilePreferencesModel;

@end

@interface ProfilePreferencesViewController : iTermPreferencesBaseViewController

@property(nonatomic, weak) IBOutlet id<ProfilePreferencesViewControllerDelegate> delegate;
@property (nonatomic) BOOL tmuxSession;
@property (nonatomic, strong) iTermVariableScope<iTermSessionScope> *scope;

// Size of tab view.
@property(nonatomic, readonly) NSSize size;

- (void)layoutSubviewsForEditCurrentSessionMode;

- (Profile *)selectedProfile;

- (void)selectGuid:(NSString *)guid;

- (void)openToProfileWithGuid:(NSString *)guid;
- (void)selectDefaultProfile;

- (void)selectFirstProfileIfNecessary;

- (void)selectGeneralTab;

// The view controllers for the profile sub-tabs (General, Colors, Text, ...), including ones
// whose tabs are currently removed because they don't apply to the selected profile type.
- (NSArray<iTermProfilePreferencesBaseViewController *> *)tabViewControllers;

// A bulk copy window for copying from a profile, with every category or only the tabs shown.
- (BulkCopyProfilePreferencesWindowController *)bulkCopyControllerForProfileWithGuid:(NSString *)guid
                                                                       allCategories:(BOOL)allCategories;

- (void)openToProfileWithGuid:(NSString *)guid
             selectGeneralTab:(BOOL)selectGeneralTab
                        scope:(iTermVariableScope<iTermSessionScope> *)scope;

- (void)openToProfileWithGuidAndEditHotKey:(NSString *)guid
                                     scope:(iTermVariableScope<iTermSessionScope> *)scope;

- (void)openToProfileWithGuid:(NSString *)guid
andEditComponentWithIdentifier:(NSString *)identifier
                        scope:(iTermVariableScope<iTermSessionScope> *)scope;

// Update views for changed backing state.
- (void)refresh;

- (void)resizeWindowForCurrentTabAnimated:(BOOL)animated;
- (void)invalidateSavedSize;

- (BOOL)hasViewController:(iTermProfilePreferencesBaseViewController *)viewController;
- (id<iTermSearchableViewController>)viewControllerWithOwnerIdentifier:(NSString *)ownerIdentifier;
- (void)didLayoutSubviewsForEditCurrentSessionMode;
- (void)switchProfilesIfNeededToRevealDocument:(iTermPreferencesSearchDocument *)document;

#if ITERM_DEBUG
// Debug-only: walk each profile sub-tab and log truncated controls. See
// -[PreferencePanel debugCheckControlTruncation].
- (void)debugCheckControlTruncationWithTopLabel:(NSString *)topLabel
                                         window:(NSWindow *)window;
#endif

@end
