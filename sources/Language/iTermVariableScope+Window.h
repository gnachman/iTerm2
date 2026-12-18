//
//  iTermVariableScope+Window.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/17/19.
//

#import "iTermVariableScope.h"

NS_ASSUME_NONNULL_BEGIN

@protocol iTermTabScope;

@protocol iTermWindowScope<NSObject>

@property (nullable, nonatomic, strong) NSString *windowTitleOverrideFormat;
@property (nullable, nonatomic, readonly) NSString *windowTitleOverride;
@property (nullable, nonatomic, readonly) iTermVariableScope<iTermTabScope> *currentTab;
@property (nullable, nonatomic, strong) NSString *windowID;
@property (nonatomic, readonly) NSRect frame;
@property (nullable, nonatomic, readonly) NSString *style;

@end

@interface iTermVariableScope(Window)<iTermWindowScope>

// With no variables (a tab not in a window, say) the scope has none of its own.
+ (instancetype)newWindowScopeWithVariables:(nullable iTermVariables *)variables
                               tabVariables:(nullable iTermVariables *)tabVariables;
@end

NS_ASSUME_NONNULL_END
