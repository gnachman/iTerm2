//
//  iTermCancelable.h
//  iTerm2
//
//  Created by George Nachman on 2/24/22.
//

#import <Foundation/Foundation.h>

@protocol iTermCancelable<NSObject>
- (void)cancelOperation;
@end

