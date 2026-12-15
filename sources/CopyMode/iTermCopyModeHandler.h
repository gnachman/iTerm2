//
//  iTermCopyModeHandler.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/13/19.
//

#import <Foundation/Foundation.h>
#import "iTermSelection.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermCopyModeHandler;
@protocol iTermCopyModeStateProtocol;
@class NSEvent;
@class PTYTextView;

// Under ARC a selector that begins with "copy" returns an owned (+1) object. These delegate
// selectors begin with copyModeHandler, so this attribute takes them out of the copy family.
// A Swift class that implements or calls them must keep the same ownership convention.
#define NOT_COPY_FAMILY __attribute__((objc_method_family( none )))

@protocol iTermCopyModeHandlerDelegate<NSObject>

- (void)copyModeHandlerDidChangeEnabledState:(iTermCopyModeHandler *)handler NOT_COPY_FAMILY;

- (void)copyModeHandlerRedraw:(iTermCopyModeHandler *)handler NOT_COPY_FAMILY;

- (id<iTermCopyModeStateProtocol>)copyModeHandlerCreateState:(iTermCopyModeHandler *)handler NOT_COPY_FAMILY;

- (void)copyModeHandler:(iTermCopyModeHandler *)handler
revealCurrentLineInState:(id<iTermCopyModeStateProtocol>)state NOT_COPY_FAMILY;

- (void)copyModeHandlerShowFindPanel:(iTermCopyModeHandler *)handler NOT_COPY_FAMILY;

- (void)copyModeHandlerCopySelection:(iTermCopyModeHandler *)handler NOT_COPY_FAMILY;

@end

@interface iTermCopyModeHandler : NSObject
@property (nonatomic, weak) id<iTermCopyModeHandlerDelegate> delegate;
@property (nonatomic) BOOL enabled;
@property (nullable, nonatomic, readonly) id<iTermCopyModeStateProtocol> state;

- (BOOL)handleEvent:(NSEvent *)event;
- (void)handleAsyncEvent:(NSEvent *)event completion:(void (^)(BOOL))completion;
- (void)handleAutoEnteringEvent:(NSEvent *)event;
- (BOOL)wouldHandleEvent:(NSEvent *)event;
- (BOOL)shouldAutoEnterWithEvent:(NSEvent *)event;
- (void)setEnabledWithoutCleverness:(BOOL)copyMode;

@end

@protocol iTermShortcutNavigationModeHandlerDelegate<NSObject>
- (void (^)(NSEvent *))shortcutNavigationActionForKeyEquivalent:(NSString *)characters;
- (void)shortcutNavigationDidComplete;
- (void)shortcutNavigationDidBegin;
- (BOOL)shortcutNavigationCharactersAreCommandPrefix:(NSString *)characters;
- (void)shortcutNavigationDidSetPrefix:(NSString *)prefix;
@end

@interface iTermShortcutNavigationModeHandler: NSObject
@property (nonatomic, weak) id<iTermShortcutNavigationModeHandlerDelegate> delegate;
@end

typedef NS_ENUM(NSUInteger, iTermSessionMode) {
    iTermSessionModeDefault,
    iTermSessionModeCopy,
    iTermSessionModeShortcutNavigation
};

@interface iTermSessionModeHandler: NSObject
@property (nonatomic, weak) id<iTermCopyModeHandlerDelegate, iTermShortcutNavigationModeHandlerDelegate> delegate;
@property (nonatomic) iTermSessionMode mode;
- (iTermCopyModeHandler *)copyModeHandler NOT_COPY_FAMILY;
@property (nonatomic, readonly) iTermShortcutNavigationModeHandler *shortcutNavigationModeHandler;
@property (nonatomic) BOOL clearSelectionsOnExit;

- (BOOL)wouldHandleEvent:(NSEvent *)event;
- (void)enterCopyModeWithoutCleverness;

- (BOOL)handleEvent:(NSEvent *)event;
- (BOOL)shouldAutoEnterWithEvent:(NSEvent *)event;
- (BOOL)previousMark;
- (BOOL)nextMark;

@end

NS_ASSUME_NONNULL_END

@protocol iTermCopyModeStateProtocol<NSObject>
@property (nonatomic) BOOL selecting;
@property (nonatomic) iTermSelectionMode mode;

- (BOOL)moveBackwardWord;
- (BOOL)moveForwardWord;

- (BOOL)moveBackwardBigWord;
- (BOOL)moveForwardBigWord;

- (BOOL)moveLeft;
- (BOOL)moveRight;

- (BOOL)moveUp;
- (BOOL)moveDown;

- (BOOL)moveToStartOfNextLine;

- (BOOL)pageUp;
- (BOOL)pageDown;
- (BOOL)pageUpHalfScreen;
- (BOOL)pageDownHalfScreen;

- (BOOL)previousMark;
- (BOOL)nextMark;

- (BOOL)moveToStart;
- (BOOL)moveToEnd;

- (BOOL)moveToStartOfIndentation;

- (BOOL)moveToBottomOfVisibleArea;
- (BOOL)moveToMiddleOfVisibleArea;
- (BOOL)moveToTopOfVisibleArea;

- (BOOL)moveToStartOfLine;
- (BOOL)moveToEndOfLine;

- (void)swap;

- (BOOL)scrollUp;
- (BOOL)scrollDown;

@optional
- (void)performAsynchronously:(void (^_Null_unspecified)(void))block completion:(void (^_Null_unspecified)(BOOL))completion;

@end
