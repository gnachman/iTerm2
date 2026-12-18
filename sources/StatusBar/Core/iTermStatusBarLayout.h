//
//  iTermStatusBarLayout.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/28/18.
//

#import <Cocoa/Cocoa.h>

#import "iTermStatusBarComponent.h"
#import "iTermStatusBarLayoutAlgorithmSetting.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, iTermStatusBarAutoRainbowStyle) {
    iTermStatusBarAutoRainbowStyleDisabled,
    iTermStatusBarAutoRainbowStyleLight,
    iTermStatusBarAutoRainbowStyleDark,
    iTermStatusBarAutoRainbowStyleAutomatic
};

extern NSString *const iTermStatusBarLayoutKeyComponents;
extern NSString *const iTermStatusBarLayoutKeyAdvancedConfiguration;

@class iTermStatusBarLayout;

@protocol iTermStatusBarLayoutDelegate<NSObject>

- (void)statusBarLayoutDidChange:(iTermStatusBarLayout *)layout;

@end

@interface iTermStatusBarAdvancedConfiguration : NSObject<NSCopying, NSSecureCoding>
@property (nullable, nonatomic, strong) NSColor *separatorColor;
@property (nullable, nonatomic, strong) NSColor *backgroundColor;
@property (nullable, nonatomic, strong) NSColor *defaultTextColor;
@property (nullable, nonatomic, strong) NSFont *font;
@property (nonatomic) iTermStatusBarLayoutAlgorithmSetting layoutAlgorithm;
@property (nonatomic) iTermStatusBarAutoRainbowStyle autoRainbowStyle;
@property (nonatomic) BOOL removeEmptyComponents;

// Draw a 1pt separator line between the status bar and the adjacent terminal
// content. When the status bar is on top the line is drawn along its bottom
// edge; when on the bottom it is drawn along its top edge.
@property (nonatomic) BOOL drawSeparatorBetweenStatusBarAndTerminal;

+ (instancetype)advancedConfigurationFromDictionary:(nullable NSDictionary *)dict;
+ (NSFont *)defaultFont;

- (NSDictionary *)dictionaryValue;

@end

@interface iTermStatusBarLayout : NSObject<NSSecureCoding>

@property (nonatomic, weak) id<iTermStatusBarLayoutDelegate> delegate;
@property (nonatomic, strong) NSArray<id<iTermStatusBarComponent>> *components;
@property (nonatomic, readonly) iTermStatusBarAdvancedConfiguration *advancedConfiguration;

- (instancetype)initWithComponents:(NSArray<id<iTermStatusBarComponent>> *)components
             advancedConfiguration:(iTermStatusBarAdvancedConfiguration *)advancedConfiguration NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithDictionary:(NSDictionary *)layout
                             scope:(nullable iTermVariableScope *)scope;
- (instancetype)initWithScope:(nullable iTermVariableScope *)scope;
- (instancetype)init NS_UNAVAILABLE;

- (NSDictionary *)dictionaryValue;

@end

NS_ASSUME_NONNULL_END
