//
//  iTermDisclosableView.h
//  iTerm2
//
//  Created by George Nachman on 11/29/16.
//
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface iTermDisclosableView : NSView

@property (nonatomic, copy, nullable) void (^requestLayout)(void);
@property (nonatomic, readonly) NSTextView *textView;

- (instancetype)initWithFrame:(NSRect)frameRect prompt:(NSString *)prompt message:(NSString *)message NS_DESIGNATED_INITIALIZER;
- (null_unspecified instancetype)init NS_UNAVAILABLE;
- (null_unspecified instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (null_unspecified instancetype)initWithCoder:(null_unspecified NSCoder *)decoder NS_UNAVAILABLE;

@end

@interface iTermScrollingDisclosableView : iTermDisclosableView
- (instancetype)initWithFrame:(NSRect)frameRect prompt:(NSString *)prompt message:(NSString *)message maximumHeight:(CGFloat)maximumHeight NS_DESIGNATED_INITIALIZER;
- (null_unspecified instancetype)initWithFrame:(NSRect)frameRect prompt:(null_unspecified NSString *)prompt message:(null_unspecified NSString *)message NS_UNAVAILABLE;
- (null_unspecified instancetype)init NS_UNAVAILABLE;
- (null_unspecified instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (null_unspecified instancetype)initWithCoder:(null_unspecified NSCoder *)decoder NS_UNAVAILABLE;
@end

// Hides auto layout from NSAlert.
@interface iTermAccessoryViewUnfucker: NSView
@property (nonatomic, readonly) NSView *contentView;

- (instancetype)initWithView:(NSView *)contentView NS_DESIGNATED_INITIALIZER;
- (null_unspecified instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (null_unspecified instancetype)initWithCoder:(null_unspecified NSCoder *)coder NS_UNAVAILABLE;

- (void)layout;

@end

NS_ASSUME_NONNULL_END
