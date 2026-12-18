//
//  iTermActionsEditingViewController.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/7/20.
//

#import <Cocoa/Cocoa.h>
#import "ProfileModel.h"

@class iTermPreferencesBaseViewController;

NS_ASSUME_NONNULL_BEGIN

@interface iTermActionsEditingViewController : NSViewController
@property (nonatomic) ProfileType profileType;

// `container` is the classic pane, for its search index; nil in the new Settings window.
- (void)defineControlsInContainer:(nullable iTermPreferencesBaseViewController *)container
                    containerView:(NSView *)containerView;
@end

NS_ASSUME_NONNULL_END
