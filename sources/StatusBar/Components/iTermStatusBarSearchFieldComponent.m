//
//  iTermStatusBarSearchFieldComponent.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/1/18.
//

#import "iTermStatusBarSearchFieldComponent.h"

#import "iTermMiniSearchFieldViewController.h"
#import "iTermPreferences.h"
#import "iTermStatusBarSetupKnobsViewController.h"
#import "NSAppearance+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSObject+iTerm.h"

NS_ASSUME_NONNULL_BEGIN

NSString *iTermStatusBarSearchComponentIsTemporaryKey = @"search: temporary";

@implementation iTermStatusBarSearchFieldComponent {
    iTermMiniSearchFieldViewController *_viewController;
}

- (CGFloat)statusBarComponentMinimumWidth {
    return 125;
}

- (void)statusBarComponentSizeView:(NSView *)view toFitWidth:(CGFloat)width {
    assert(view == _viewController.view);
    [_viewController sizeToFitSize:NSMakeSize(width, view.frame.size.height)];
}

- (CGFloat)statusBarComponentPreferredWidth {
    return 200;
}

- (BOOL)statusBarComponentCanStretch {
    return YES;
}

#pragma mark - iTermStatusBarComponent

- (NSString *)statusBarComponentShortDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarSearch.ShortDescription", nil, [NSBundle mainBundle], @"Search Tool", @"Name of a status bar component");
}

- (NSString *)statusBarComponentDetailedDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarSearch.DetailedDescription", nil, [NSBundle mainBundle], @"Search tool to find text in the terminal window.", @"Description of the “Search Tool” status bar component");
}

- (NSArray<iTermStatusBarComponentKnob *> *)statusBarComponentKnobs {
    return @[
        [[iTermStatusBarComponentKnob alloc] initWithLabelText:NSLocalizedStringWithDefaultValue(@"StatusBarKnob.Color", nil, [NSBundle mainBundle], @"Color", @"Label for a status bar component setting: the component’s color")
                                                          type:iTermStatusBarComponentKnobTypeColor
                                                   placeholder:nil
                                                  defaultValue:nil
                                                           key:iTermStatusBarSharedTextColorKey]
    ];
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    return NSLocalizedStringWithDefaultValue(@"StatusBarSearch.Exemplar", nil, [NSBundle mainBundle], @"🔎 Search", @"Sample appearance of the “Search Tool” status bar component");
}

- (NSView *)statusBarComponentView {
    [self updateForTerminalBackgroundColor];
    return self.statusBarComponentSearchViewController.view;
}

- (void)statusBarTerminalBackgroundColorDidChange {
    [self updateForTerminalBackgroundColor];
}

- (void)updateForTerminalBackgroundColor {
    NSView *view = self.statusBarComponentSearchViewController.view;
    const iTermPreferencesTabStyle tabStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    NSColor *backgroundColor = [self.delegate statusBarComponentEffectiveBackgroundColor:self];
    const BOOL backgroundIsDark = backgroundColor.isDark;
    if (tabStyle == TAB_STYLE_MINIMAL) {
        if ([self.delegate statusBarComponentTerminalBackgroundColorIsDark:self]) {
            view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        } else {
            view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        }
    } else if (backgroundColor != nil &&
               view.effectiveAppearance != nil &&
               backgroundIsDark != view.superview.effectiveAppearance.it_isDark) {
        view.appearance = backgroundIsDark ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    } else {
        view.appearance = nil;
    }
}

- (nullable NSViewController<iTermFindViewController> *)statusBarComponentSearchViewController {
    if (!_viewController) {
        _viewController = [[iTermMiniSearchFieldViewController alloc] initWithNibName:@"iTermMiniSearchFieldViewController"
                                                                               bundle:[NSBundle bundleForClass:self.class]];
        const BOOL canClose = [self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues][iTermStatusBarSearchComponentIsTemporaryKey] boolValue];
        _viewController.canClose = canClose;

        if (self.advancedConfiguration.font) {
            [_viewController setFont:self.advancedConfiguration.font];
        }
    }
    return _viewController;
}

- (CGFloat)statusBarComponentVerticalOffset {
    return 0;
}

- (void)statusBarComponentUpdateColors {
    NSColor *color = [self statusBarTextColor] ?: [self.delegate statusBarComponentDefaultTextColor];
    if (color) {
        _viewController.tintColor = color;
    }
}

- (NSColor * _Nullable)statusBarTextColor {
    NSDictionary *knobValues = [NSDictionary castFrom:self.configuration[iTermStatusBarComponentConfigurationKeyKnobValues]];
    NSDictionary *colorDict = [NSDictionary castFrom:knobValues[iTermStatusBarSharedTextColorKey]];
    NSColor *color = [colorDict colorValue];
    if (color) {
        return color;
    }
    return [self defaultTextColor] ?: [self.delegate statusBarComponentDefaultTextColor];
}

@end

NS_ASSUME_NONNULL_END
