//
//  iTermStatusBarSpringComponent.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/30/18.
//

#import "iTermStatusBarSpringComponent.h"

#import "NSDictionary+iTerm.h"

NS_ASSUME_NONNULL_BEGIN

static NSString *const iTermStatusBarSpringComponentSpringConstantKey = @"iTermStatusBarSpringComponentSpringConstantKey";
static NSString *const iTermStatusBarSpringComponentSizeMultipleKey = @"iTermStatusBarSpringComponentSizeMultipleKey";

@implementation iTermStatusBarSpringComponent {
    NSView *_view;
}

+ (instancetype)springComponentWithCompressionResistance:(double)compressionResistance {
    NSDictionary *knobs = @{ iTermStatusBarSpringComponentSpringConstantKey: @(compressionResistance) };
    NSDictionary *configuration = @{ iTermStatusBarComponentConfigurationKeyKnobValues: knobs };
    return [[iTermStatusBarSpringComponent alloc] initWithConfiguration:configuration
                                                                  scope:nil];
}

- (instancetype)initWithConfiguration:(NSDictionary<iTermStatusBarComponentConfigurationKey,id> *)configuration scope:(nullable iTermVariableScope *)scope {
    return [super initWithConfiguration:configuration scope:scope];
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    switch (self.advancedConfiguration.layoutAlgorithm) {
        case iTermStatusBarLayoutAlgorithmSettingStable:
            return @"       ";
        case iTermStatusBarLayoutAlgorithmSettingTightlyPacked:
            return @"║〜〜║";
    }
}

- (NSString *)statusBarComponentShortDescription {
    switch (self.advancedConfiguration.layoutAlgorithm) {
        case iTermStatusBarLayoutAlgorithmSettingStable:
            return NSLocalizedStringWithDefaultValue(@"StatusBarSpring.EmptySpaceShortDescription", nil, [NSBundle mainBundle], @"Empty Space", @"Name of a status bar component that fills unused space");
        case iTermStatusBarLayoutAlgorithmSettingTightlyPacked:
            return NSLocalizedStringWithDefaultValue(@"StatusBarSpring.ShortDescription", nil, [NSBundle mainBundle], @"Spring", @"Name of a status bar component that stretches like a mechanical spring to push other components apart");
    }
}

- (NSString *)statusBarComponentDetailedDescription {
    switch (self.advancedConfiguration.layoutAlgorithm) {
        case iTermStatusBarLayoutAlgorithmSettingStable:
            return NSLocalizedStringWithDefaultValue(@"StatusBarSpring.EmptySpaceDetailedDescription", nil, [NSBundle mainBundle], @"Empty space that draws only a background color.", @"Description of the “Empty Space” status bar component");
        case iTermStatusBarLayoutAlgorithmSettingTightlyPacked:
            return NSLocalizedStringWithDefaultValue(@"StatusBarSpring.DetailedDescription", nil, [NSBundle mainBundle], @"Pushes items apart. Use one spring to right-align status bar elements that follow it. Use two to center those in between.", @"Description of the “Spring” status bar component");
    }
}

- (NSView *)statusBarComponentView {
    if (!_view) {
        _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, self.statusBarComponentMinimumWidth, 0)];
        _view.wantsLayer = YES;
        _view.layer.backgroundColor = [self color].CGColor;
    }
    return _view;
}

- (void)statusBarComponentSizeView:(NSView *)view toFitWidth:(CGFloat)width {
    NSRect rect = view.frame;
    rect.size.width = width;
    rect.size.height = view.superview.frame.size.height;
    view.frame = rect;
}

- (CGFloat)statusBarComponentMinimumWidth {
    return 0;
}

- (nullable NSColor *)color {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    return [knobValues[iTermStatusBarSharedBackgroundColorKey] colorValue] ?: [self statusBarBackgroundColor];
}

- (NSArray<iTermStatusBarComponentKnob *> *)statusBarComponentKnobs {
    iTermStatusBarComponentKnob *springConstantKnob = nil;

    switch (self.advancedConfiguration.layoutAlgorithm) {
        case iTermStatusBarLayoutAlgorithmSettingTightlyPacked:
            springConstantKnob =
            [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarKnob.CompressionResistance", nil, [NSBundle mainBundle], @"Compression Resistance:", @"Label for a status bar component setting: how strongly the component resists being shrunk")
                                                              type:iTermStatusBarComponentKnobTypeDouble
                                                       placeholder:@""
                                                      defaultValue:@0.01
                                                               key:iTermStatusBarSpringComponentSpringConstantKey];
            break;
        case iTermStatusBarLayoutAlgorithmSettingStable:
            springConstantKnob =
            [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarKnob.SizeMultiple", nil, [NSBundle mainBundle], @"Size Multiple:", @"Label for a status bar component setting: size relative to other stretchable components")
                                                              type:iTermStatusBarComponentKnobTypeDouble
                                                       placeholder:@""
                                                      defaultValue:@1
                                                               key:iTermStatusBarSpringComponentSizeMultipleKey];
            break;
    }
    iTermStatusBarComponentKnob *backgroundColorKnob =
    [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarKnob.Color", nil, [NSBundle mainBundle], @"Color", @"Label for a status bar component setting: the component’s color")
                                                      type:iTermStatusBarComponentKnobTypeColor
                                               placeholder:nil
                                              defaultValue:nil
                                                       key:iTermStatusBarSharedBackgroundColorKey];
    return @[ springConstantKnob, backgroundColorKnob ];
}

+ (NSDictionary *)statusBarComponentDefaultKnobs {
    NSDictionary *fromSuper = [super statusBarComponentDefaultKnobs];
    return [fromSuper dictionaryByMergingDictionary:@{ iTermStatusBarSpringComponentSpringConstantKey: @0.01,
                                                       iTermStatusBarSpringComponentSizeMultipleKey: @1 }];
}

- (CGFloat)statusBarComponentSpringConstant {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    NSNumber *number;
    switch (self.advancedConfiguration.layoutAlgorithm) {
        case iTermStatusBarLayoutAlgorithmSettingTightlyPacked:
            number = knobValues[iTermStatusBarSpringComponentSpringConstantKey];
            break;
        case iTermStatusBarLayoutAlgorithmSettingStable:
            number = knobValues[iTermStatusBarSpringComponentSizeMultipleKey];
            break;
    }
    return MAX(0.01, number ? number.doubleValue : 1);
}

- (BOOL)statusBarComponentCanStretch {
    return YES;
}

- (CGFloat)statusBarComponentPreferredWidth {
    return INFINITY;
}

- (BOOL)statusBarComponentHasMargins {
    return NO;
}

@end

NS_ASSUME_NONNULL_END
