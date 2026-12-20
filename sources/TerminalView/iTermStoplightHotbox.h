//
//  iTermStoplightHotbox.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/7/18.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol iTermHotboxSuppressing<NSObject>
- (BOOL)supressesHotbox;
@end

@protocol iTermStoplightHotboxDelegate<NSObject>
// Returns whether the hotbox was revealed. While it is not revealed, clicks
// pass through it.
- (BOOL)stoplightHotboxMouseEnter;
// Called whenever the mouse leaves, whether or not the hotbox was revealed.
- (void)stoplightHotboxMouseExit;
- (NSColor *)stoplightHotboxColor;
- (NSColor *)stoplightHotboxOutlineColor;
- (BOOL)stoplightHotboxCanDrag;
@end

NS_ASSUME_NONNULL_END
