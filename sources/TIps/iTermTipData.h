//
//  iTermTipData.h
//  iTerm2
//
//  Created by George Nachman on 6/19/15.
//
//

#import <Foundation/Foundation.h>

// Dictionary keys
extern NSString *const kTipTitleKey;
extern NSString *const kTipBodyKey;
extern NSString *const kTipUrlKey;
// An NSNumber holding an iTermSettingsPathReference, for a tip whose body names a place in
// Settings. The body has a %@ for the path, which goes in when the tip is shown.
extern NSString *const kTipSettingsPathReferenceKey;

@interface iTermTipData : NSObject

+ (NSDictionary *)allTips;

@end
