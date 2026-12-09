//
//  iTermStatusBarProgressComponent.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/26/18.
//

#import "iTermStatusBarProgressComponent.h"

#import "NSImage+iTerm.h"
#import "PasteViewController.h"

NS_ASSUME_NONNULL_BEGIN

@interface iTermStatusBarProgressComponent()<PasteViewControllerDelegate>
@end

@implementation iTermStatusBarProgressComponent {
    PasteViewController *_viewController;
}

- (CGFloat)statusBarComponentMinimumWidth {
    return 125;
}

- (void)statusBarComponentSizeView:(NSView *)view toFitWidth:(CGFloat)width {
    assert(view == _viewController.view);
    NSRect rect = view.frame;
    rect.size.width = width;
    rect.size.height = 18;
    view.frame = rect;
}

- (CGFloat)statusBarComponentPreferredWidth {
    return 200;
}

- (BOOL)statusBarComponentCanStretch {
    return YES;
}

#pragma mark - iTermStatusBarComponent

- (nullable NSImage *)statusBarComponentIcon {
    return [NSImage it_cacheableImageNamed:@"StatusBarIconPaste" forClass:[self class]];
}


- (NSString *)statusBarComponentShortDescription {
    return NSLocalizedStringWithDefaultValue(@"StatusBarProgress.ShortDescription", nil, [NSBundle mainBundle], @"Progress Indicator", @"Name of a status bar component");
}

- (NSString *)statusBarComponentDetailedDescription {
    [self doesNotRecognizeSelector:_cmd];
    return NSLocalizedStringWithDefaultValue(@"StatusBarProgress.DetailedDescription", nil, [NSBundle mainBundle], @"Generic progress indicator", @"Description of the “Progress Indicator” status bar component");
}

- (NSArray<iTermStatusBarComponentKnob *> *)statusBarComponentKnobs {
    return @[];
}

- (id)statusBarComponentExemplarWithBackgroundColor:(NSColor *)backgroundColor
                                          textColor:(NSColor *)textColor {
    [self doesNotRecognizeSelector:_cmd];
    return @"[=== ]";
}

- (NSView *)statusBarComponentView {
    if (!_viewController) {
        _viewController = [[PasteViewController alloc] initWithContext:self.pasteContext
                                                                length:self.bufferLength
                                                                  mini:YES];
        _viewController.delegate = self;
    }
    return _viewController.view;
}

- (void)statusBarDefaultTextColorDidChange {
    [_viewController updateLabelColor];
}

- (void)setRemainingLength:(int)remainingLength {
    _viewController.remainingLength = remainingLength;
}

- (int)remainingLength {
    return _viewController.remainingLength;
}

- (void)setWaitingForPrompt:(BOOL)waitingForPrompt {
    [_viewController setWaitingForPrompt:waitingForPrompt];
}

- (void)showKeystrokeQueuedHint {
    [_viewController showKeystrokeQueuedHint];
}

#pragma mark - PasteViewControllerDelegate

- (void)pasteViewControllerDidCancel {
    [self.progressDelegate statusBarProgressComponentDidCancel];
}

- (void)pasteViewControllerDidSetKeystrokePassthrough:(BOOL)on {
    [self.progressDelegate statusBarProgressComponentDidSetKeystrokePassthrough:on];
}

@end

NS_ASSUME_NONNULL_END
