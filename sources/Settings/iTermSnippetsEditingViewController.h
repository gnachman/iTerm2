//
//  iTermSnippetsEditingViewController.h
//  iTerm2
//
//  Created by George Nachman on 9/7/20.
//

#import <Cocoa/Cocoa.h>

@class iTermPreferencesBaseViewController;

NS_ASSUME_NONNULL_BEGIN

@interface iTermSnippetsEditingViewController : NSViewController

// `container` is the classic pane, for its search index; nil in the new Settings window.
- (void)defineControlsInContainer:(nullable iTermPreferencesBaseViewController *)container
                    containerView:(NSView *)containerView;

@end

NS_ASSUME_NONNULL_END
