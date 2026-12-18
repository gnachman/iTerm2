//
//  iTermStatusBarNetworkUtilizationComponent.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/21/18.
//

#import "iTermStatusBarNetworkUtilizationComponent.h"

#import "iTermNetworkUtilization.h"

#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSStringITerm.h"
#import "NSView+iTerm.h"

static const CGFloat iTermNetworkUtilizationWidth = 170;
static NSString *const iTermStatusBarNetworkUtilizationComponentKnobKeyDownloadColor = @"Network download color";
static NSString *const iTermStatusBarNetworkUtilizationComponentKnobKeyUploadColor = @"Network upload color";
static NSString *const iTermStatusBarNetworkUtilizationComponentKnobKeyDownloadTextColor = @"Network download text color";
static NSString *const iTermStatusBarNetworkUtilizationComponentKnobKeyUploadTextColor = @"Network upload text color";

NS_ASSUME_NONNULL_BEGIN

@implementation iTermStatusBarNetworkUtilizationComponent {
    double _ceiling;
}

- (instancetype)initWithConfiguration:(NSDictionary<iTermStatusBarComponentConfigurationKey,id> *)configuration
                                scope:(nullable iTermVariableScope *)scope {
    self = [super initWithConfiguration:configuration scope:scope];
    if (self) {
        _ceiling = 1;
        __weak __typeof(self) weakSelf = self;
        [[iTermNetworkUtilization sharedInstance] addSubscriber:self block:^(double down, double up) {
            [weakSelf updateWithDown:down up:up];
        }];
    }
    return self;
}

- (NSArray<iTermStatusBarComponentKnob *> *)statusBarComponentKnobs {
    NSArray<iTermStatusBarComponentKnob *> *knobs = [super statusBarComponentKnobs];

    iTermStatusBarComponentKnob *downloadColorKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarNetwork.DownloadColor", nil, [NSBundle mainBundle], @"Download Color:", @"Label for a status bar component setting: graph color for downloads in the network component")
                                                          type:iTermStatusBarComponentKnobTypeColor
                                                   placeholder:nil
                                                  defaultValue:nil
                                                           key:iTermStatusBarNetworkUtilizationComponentKnobKeyDownloadColor];

    iTermStatusBarComponentKnob *downloadTextColorKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarNetwork.DownloadTextColor", nil, [NSBundle mainBundle], @"Download Text Color:", @"Label for a status bar component setting: text color for downloads in the network component")
                                                          type:iTermStatusBarComponentKnobTypeColor
                                                   placeholder:nil
                                                  defaultValue:nil
                                                           key:iTermStatusBarNetworkUtilizationComponentKnobKeyDownloadTextColor];
    iTermStatusBarComponentKnob *uploadColorKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarNetwork.UploadColor", nil, [NSBundle mainBundle], @"Upload Color:", @"Label for a status bar component setting: graph color for uploads in the network component")
                                                          type:iTermStatusBarComponentKnobTypeColor
                                                   placeholder:nil
                                                  defaultValue:nil
                                                           key:iTermStatusBarNetworkUtilizationComponentKnobKeyUploadColor];

    iTermStatusBarComponentKnob *uploadTextColorKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarNetwork.UploadTextColor", nil, [NSBundle mainBundle], @"Upload Text Color:", @"Label for a status bar component setting: text color for uploads in the network component")
                                                          type:iTermStatusBarComponentKnobTypeColor
                                                   placeholder:nil
                                                  defaultValue:nil
                                                           key:iTermStatusBarNetworkUtilizationComponentKnobKeyUploadTextColor];

    return [knobs arrayByAddingObjectsFromArray:@[downloadColorKnob, downloadTextColorKnob, uploadColorKnob, uploadTextColorKnob]];
}

- (nullable NSImage *)statusBarComponentIcon {
    return [NSImage it_cacheableImageNamed:@"StatusBarIconNetwork" forClass:[self class]];
}

- (NSString *)statusBarComponentShortDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarNetwork.ShortDescription", nil, [NSBundle mainBundle], @"Network Throughput", @"Name of a status bar component");
}

- (NSString *)statusBarComponentDetailedDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarNetwork.DetailedDescription", nil, [NSBundle mainBundle], @"Shows current network throughput.", @"Description of the “Network Throughput” status bar component");
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    return @"2 MB↓ ▃▃▅▂ 1 MB↑";
}

- (BOOL)statusBarComponentCanStretch {
    return NO;
}

- (CGFloat)statusBarComponentMinimumWidth {
    return iTermNetworkUtilizationWidth;
}

- (CGFloat)statusBarComponentPreferredWidth {
    return iTermNetworkUtilizationWidth;
}

- (NSColor *)uploadColor {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    return [knobValues[iTermStatusBarNetworkUtilizationComponentKnobKeyUploadColor] colorValue] ?: [NSColor redColor];
}

- (NSColor *)downloadColor {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    return [knobValues[iTermStatusBarNetworkUtilizationComponentKnobKeyDownloadColor] colorValue] ?: [NSColor blueColor];
}

- (iTermStatusBarSparklinesModel *)sparklinesModel {
    NSArray<iTermNetworkUtilizationSample *> *samples =
    [[iTermNetworkUtilization sharedInstance] samples];

    NSArray<NSNumber *> *readValues = [samples mapWithBlock:^id(iTermNetworkUtilizationSample *anObject) {
        return @(anObject.bytesPerSecondRead);
    }];
    iTermStatusBarTimeSeries *readTimeSeries = [[iTermStatusBarTimeSeries alloc] initWithValues:readValues];
    iTermStatusBarTimeSeriesRendition *readRendition =
    [[iTermStatusBarTimeSeriesRendition alloc] initWithTimeSeries:readTimeSeries
                                                            color:[self downloadColor]];

    NSArray<NSNumber *> *writeValues = [samples mapWithBlock:^id(iTermNetworkUtilizationSample *anObject) {
        return @(anObject.bytesPerSecondWrite);
    }];
    iTermStatusBarTimeSeries *writeTimeSeries = [[iTermStatusBarTimeSeries alloc] initWithValues:writeValues];
    iTermStatusBarTimeSeriesRendition *writeRendition =
    [[iTermStatusBarTimeSeriesRendition alloc] initWithTimeSeries:writeTimeSeries
                                                            color:[self uploadColor]];

    return [[iTermStatusBarSparklinesModel alloc] initWithDictionary:@{ @"read": readRendition,
                                                                        @"write": writeRendition  }];
}

- (double)ceiling {
    return _ceiling;
}

- (double)downThroughput {
    return [[[[iTermNetworkUtilization sharedInstance] samples] lastObject] bytesPerSecondRead];
}

- (double)upThroughput {
    return [[[[iTermNetworkUtilization sharedInstance] samples] lastObject] bytesPerSecondWrite];
}

- (NSFont *)font {
    return self.advancedConfiguration.font ?: [iTermStatusBarAdvancedConfiguration defaultFont];
}

- (NSColor *)colorForKey:(NSString *)key {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    return [knobValues[key] colorValue];
}

- (NSDictionary *)leftAttributes {
    NSMutableParagraphStyle *leftAlignStyle =
        [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    [leftAlignStyle setAlignment:NSTextAlignmentLeft];
    [leftAlignStyle setLineBreakMode:NSLineBreakByTruncatingTail];

    NSColor *textColor = [self colorForKey:iTermStatusBarNetworkUtilizationComponentKnobKeyDownloadTextColor] ?: self.textColor;
    return @{ NSParagraphStyleAttributeName: leftAlignStyle,
              NSFontAttributeName: self.font,
              NSForegroundColorAttributeName: textColor };
}

- (NSDictionary *)rightAttributes {
    NSMutableParagraphStyle *rightAlignStyle =
        [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    [rightAlignStyle setAlignment:NSTextAlignmentRight];
    [rightAlignStyle setLineBreakMode:NSLineBreakByTruncatingTail];
    NSColor *textColor = [self colorForKey:iTermStatusBarNetworkUtilizationComponentKnobKeyUploadTextColor] ?: self.textColor;
    return @{ NSParagraphStyleAttributeName: rightAlignStyle,
              NSFontAttributeName: self.font,
              NSForegroundColorAttributeName: textColor };
}

- (NSString * _Nullable)leftText {
    return [NSString stringWithFormat:@"%@↓", [NSString it_formatBytesCompact:self.downThroughput]];
}

- (NSString * _Nullable)rightText {
    return [NSString stringWithFormat:@"%@↑", [NSString it_formatBytesCompact:self.upThroughput]];
}

- (CGSize)rightSize {
    NSString *longest = @"123.0 TB↑";
    return [longest sizeWithAttributes:self.rightAttributes];
}

- (CGSize)leftSize {
    NSString *longest = @"123.0 TB↓";
    return [longest sizeWithAttributes:self.leftAttributes];
}

#pragma mark - Private

- (void)updateWithDown:(double)down up:(double)up {
    _ceiling = self.sparklinesModel.maximumValue.doubleValue;
    [self invalidate];
}

@end

NS_ASSUME_NONNULL_END
