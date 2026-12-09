//
//  iTermStatusBarFunctionCallComponent.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/9/18.
//

#import "iTermStatusBarFunctionCallComponent.h"

#import "iTermScriptFunctionCall.h"
#import "iTermStatusBarSetupKnobsViewController.h"
#import "iTermVariableScope.h"
#import "NSDictionary+iTerm.h"
#import "NSObject+iTerm.h"

NS_ASSUME_NONNULL_BEGIN

static NSString *const iTermStatusBarFunctionInvocationKey = @"function invocation";
static NSString *const iTermStatusBarLabelKey = @"label";
static NSString *const iTermStatusBarTimeoutKey = @"timeout";

@implementation iTermStatusBarFunctionCallComponent {
    NSButton *_button;
    NSButton *_measuringButton;
}

- (NSArray<iTermStatusBarComponentKnob *> *)statusBarComponentKnobs {
    iTermStatusBarComponentKnob *labelKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarFunctionCall.Label", nil, [NSBundle mainBundle], @"Label:", @"Label for a status bar component setting: the text on the button")
                                                          type:iTermStatusBarComponentKnobTypeText
                                                   placeholder:NSLocalizedStringWithDefaultValue(@"StatusBarFunctionCall.LabelPlaceholder", nil, [NSBundle mainBundle], @"Button Label", @"Placeholder in the field for the text on a status bar button")
                                                  defaultValue:nil
                                                           key:iTermStatusBarLabelKey];
    iTermStatusBarComponentKnob *invocationKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarFunctionCall.Invocation", nil, [NSBundle mainBundle], @"Function call:", @"Label for a status bar component setting: the script function to call")
                                                          type:iTermStatusBarComponentKnobTypeInvocation
                                                   placeholder:@"foo(bar: \"baz\")"
                                                  defaultValue:nil
                                                           key:iTermStatusBarFunctionInvocationKey];
    iTermStatusBarComponentKnob *timeoutKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarFunctionCall.Timeout", nil, [NSBundle mainBundle], @"Timeout (seconds):", @"Label for a status bar component setting: how long to wait for the script function")
                                                          type:iTermStatusBarComponentKnobTypeDouble
                                                   placeholder:nil
                                                  defaultValue:self.class.statusBarComponentDefaultKnobs[iTermStatusBarTimeoutKey]
                                                           key:iTermStatusBarTimeoutKey];
    iTermStatusBarComponentKnob *backgroundColorKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarAttributedText.BackgroundColorLabel", nil, [NSBundle mainBundle], @"Background Color:", @"Label for the background color knob in the attributed text status bar component")
                                                          type:iTermStatusBarComponentKnobTypeColor
                                                   placeholder:nil
                                                  defaultValue:nil
                                                           key:iTermStatusBarSharedBackgroundColorKey];
    iTermStatusBarComponentKnob *textColorKnob =
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarAttributedText.TextColorLabel", nil, [NSBundle mainBundle], @"Text Color:", @"Label for the text color knob in the attributed text status bar component")
                                                          type:iTermStatusBarComponentKnobTypeColor
                                                   placeholder:nil
                                                  defaultValue:nil
                                                           key:iTermStatusBarSharedTextColorKey];

    return [@[ labelKnob, invocationKnob, timeoutKnob, backgroundColorKnob, textColorKnob ] arrayByAddingObjectsFromArray:[super statusBarComponentKnobs]];
}

+ (NSDictionary *)statusBarComponentDefaultKnobs {
    NSDictionary *fromSuper = [super statusBarComponentDefaultKnobs];
    return [fromSuper dictionaryByMergingDictionary:@{ iTermStatusBarTimeoutKey: @5 }];
}

- (NSAttributedString *)attributedString {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    [style setAlignment:NSTextAlignmentLeft];
    style.lineBreakMode = NSLineBreakByTruncatingTail;

    NSDictionary *attributes = @{ NSForegroundColorAttributeName: self.textColor ?: [NSNull null],
                                  NSParagraphStyleAttributeName: style };
    return [[NSAttributedString alloc] initWithString:self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues][iTermStatusBarLabelKey] ?: @""
                                           attributes:[attributes dictionaryByRemovingNullValues]];
}

- (NSButton *)newButton {
    NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
    button.controlSize = NSControlSizeRegular;
    button.attributedTitle = self.attributedString;
    NSColor *color = self.backgroundColor;
    button.bezelColor = color;
    button.bordered = NO;
    [button setButtonType:NSButtonTypeMomentaryLight];
    button.bezelStyle = NSBezelStyleRounded;
    button.target = self;
    button.action = @selector(buttonPushed:);
    [button sizeToFit];
    return button;
}

- (NSColor *)backgroundColor {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    return [knobValues[iTermStatusBarSharedBackgroundColorKey] colorValue] ?: [super statusBarBackgroundColor];
}

- (NSColor *)textColor {
    NSDictionary *knobValues = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues];
    return [knobValues[iTermStatusBarSharedTextColorKey] colorValue] ?: ([self defaultTextColor] ?: [self.delegate statusBarComponentDefaultTextColor]);
}

- (nullable NSColor *)statusBarTextColor {
    return [self textColor];
}

- (nullable NSColor *)statusBarBackgroundColor {
    return [self backgroundColor];
}

- (void)statusBarDefaultTextColorDidChange {
    _button.attributedTitle = self.attributedString;
}

- (void)statusBarTerminalBackgroundColorDidChange {
    NSColor *color = self.backgroundColor;
    _button.bezelColor = color;
}

- (NSButton *)button {
    if (!_button) {
        _button = [self newButton];
    }
    return _button;
}

- (CGFloat)statusBarComponentPreferredWidth {
    return _button.frame.size.width;
}

- (void)statusBarComponentSizeView:(NSView *)view toFitWidth:(CGFloat)width {
    [_button sizeToFit];
}

- (CGFloat)statusBarComponentMinimumWidth {
    if (!_measuringButton) {
        _measuringButton = [self newButton];
    }
    _measuringButton.attributedTitle = self.attributedString;
    [_measuringButton sizeToFit];
    return [_measuringButton frame].size.width;
}

- (NSString *)statusBarComponentShortDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarFunctionCall.ShortDescription", nil, [NSBundle mainBundle], @"Call Script Function", @"Name of a status bar component");
}

- (BOOL)statusBarComponentCanStretch {
    return NO;
}

- (NSString *)statusBarComponentDetailedDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarFunctionCall.DetailedDescription", nil, [NSBundle mainBundle], @"Adds a button that invokes a script function with a user-provided invocation.", @"Description of the “Call Script Function” status bar component");
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    NSString *label = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues][iTermStatusBarLabelKey];
    if (label.length) {
        return label;
    }
    return @"foo(bar: \"baz\")";
}

- (CGFloat)statusBarComponentVerticalOffset {
    return 0.5;
}

#pragma mark - iTermStatusBarComponent

- (NSView *)statusBarComponentView {
    return self.button;
}

#pragma mark - Actions

- (void)buttonPushed:(id)sender {
    NSString *invocation = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues][iTermStatusBarFunctionInvocationKey];
    double timeout = [self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues][iTermStatusBarTimeoutKey] doubleValue];
    __weak __typeof(self) weakSelf = self;
    [iTermScriptFunctionCall callFunction:invocation
                                  timeout:timeout
                       sideEffectsAllowed:YES
                                    scope:weakSelf.scope
                               retainSelf:YES
                               completion:^(id value, NSError *error, NSSet<NSString *> *dependencies) {
        if (error) {
            NSString *label = self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues][iTermStatusBarLabelKey] ?: @"";
            [weakSelf.delegate statusBarComponent:self reportScriptingError:error forInvocation:invocation origin:label];
        }
    }];
}

@end

NS_ASSUME_NONNULL_END
