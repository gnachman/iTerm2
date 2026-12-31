//
//  PTYMouseHandler.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/29/20.
//

#import <Cocoa/Cocoa.h>

#import "iTermClickSideEffects.h"
#import "iTermOpenStyle.h"
#import "iTermSwipeHandler.h"
#import "PointerController.h"
#import "VT100GridTypes.h"
#import "VT100Terminal.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermMouseReportingFrustrationDetector;
@class iTermSelection;
@class iTermSelectionScrollHelper;
@class PTYMouseHandler;
@class ThreeFingerTapGestureRecognizer;

@protocol iTermMouseReportingFrustrationDetectorDelegate<NSObject>
- (void)mouseReportingFrustrationDetectorDidDetectFrustration:(iTermMouseReportingFrustrationDetector *)sender;
@end

@protocol PTYMouseHandlerDelegate<NSObject>
- (BOOL)mouseHandlerViewHasFocus:(PTYMouseHandler *)handler;
- (void)mouseHandlerMakeFirstResponder:(PTYMouseHandler *)handler;
- (void)mouseHandler:(PTYMouseHandler *)handler willBeginDragPaneWithEvent:(NSEvent *)event;
- (BOOL)mouseHandlerSessionIsLocked:(PTYMouseHandler *)handler;
- (BOOL)mouseHandlerIsInKeyWindow:(PTYMouseHandler *)handler;

// Return (-1,-1) to ignore the click.
- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
                    clickPoint:(NSEvent *)event
                 allowOverflow:(BOOL)allowRightMarginOverflow
                    firstMouse:(BOOL)firstMouse;
// The visual grid coordinate under the mouse, which may be the right edge of the row. Unlike
// mouseHandler:clickPoint:allowOverflow:firstMouse:, which performs a single click's actions on
// mouse-up, this has no side effects.
- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
    clickPointWithRightMarginOverflowForEvent:(NSEvent *)event;
- (BOOL)mouseHandler:(PTYMouseHandler *)handler
      coordIsMutable:(VT100GridCoord)coord;
- (MouseMode)mouseHandlerMouseMode:(PTYMouseHandler *)handler;
- (BOOL)mouseHandlerReportingAllowed:(PTYMouseHandler *)handler;
- (void)mouseHandlerDidSingleClick:(PTYMouseHandler *)handler
                             event:(NSEvent *)event;
- (iTermSelection *)mouseHandlerCurrentSelection:(PTYMouseHandler *)handler;
- (id<iTermImageInfoReading>)mouseHandler:(PTYMouseHandler *)handler imageAt:(VT100GridCoord)coord;
- (void)mouseHandlerLockScrolling:(PTYMouseHandler *)handler;
- (void)mouseHandlerUnlockScrolling:(PTYMouseHandler *)handler;
- (void)mouseHandlerDidMutateState:(PTYMouseHandler *)handler;
- (void)mouseHandlerDidInferScrollingIntent:(PTYMouseHandler *)handler trying:(BOOL)trying;
- (BOOL)mouseHandlerAlternateScrollModeIsEnabled:(PTYMouseHandler *)handler
                                    verticalOnly:(out BOOL *)verticalOnly;
- (void)mouseHandlerOpenTargetWithEvent:(NSEvent *)event
                           inBackground:(BOOL)inBackground
                                  style:(iTermOpenStyle)style
               smartSelectionActionsOnly:(BOOL)smartSelectionActionsOnly;
- (BOOL)mouseHandlerIsScrolledToBottom:(PTYMouseHandler *)handler;
- (VT100GridCoord)mouseHandlerCoordForPointInWindow:(NSPoint)point;
- (VT100GridCoord)mouseHandlerCoordForPointInView:(NSPoint)point;
// Converts a visual grid coordinate (where the mouse physically is) to the
// logical coordinate the selection model uses. A no-op unless the line is
// bidi-reordered, so left-to-right text is unaffected. The right edge of the row
// (x == width) converts as the cell beside it on a right-to-left paragraph.
- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
        logicalCoordForVisualCoord:(VT100GridCoord)visualCoord;
// Like mouseHandler:logicalCoordForVisualCoord:, but for a boundary between cells, such as the end
// of a character selection. On a right-to-left run the left edge of a cell is its logical end.
- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
  logicalBoundaryForVisualBoundary:(VT100GridCoord)visualBoundary;
// Converts a visual click that extends the selection, as a boundary or a cell according to the
// mode the extension will use.
- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
logicalCoordForExtendingSelectionAtVisualCoord:(VT100GridCoord)visualCoord;
// Converts the live-screen coordinate the mouse is over to the one to send in a
// mouse report. A no-op unless the line is bidi-reordered.
- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
    reportableCoordForVisualCoord:(VT100GridCoord)visualCoord;

- (NSPoint)mouseHandlerReportablePointForPointInView:(NSPoint)point;
- (void)mouseHandlerMoveCursorToCoord:(VT100GridCoord)coord
                             forEvent:(NSEvent *)event;
- (void)mouseHandlerSetFindOnPageCursorCoord:(VT100GridCoord)clickPoint;
- (BOOL)mouseHandlerAtPasswordPrompt:(PTYMouseHandler *)handler;
- (VT100GridCoord)mouseHandlerCursorCoord:(PTYMouseHandler *)handler;
- (void)mouseHandlerOpenPasswordManager:(PTYMouseHandler *)handler;
- (BOOL)mouseHandler:(PTYMouseHandler *)handler getFindOnPageCursor:(VT100GridCoord *)coord;
- (void)mouseHandlerResetFindOnPageCursor:(PTYMouseHandler *)handler;
- (BOOL)mouseHandlerIsValid:(PTYMouseHandler *)handler;
- (void)mouseHandlerCopy:(PTYMouseHandler *)handler;
- (NSPoint)mouseHandler:(PTYMouseHandler *)handler
      viewCoordForEvent:(NSEvent *)event
                clipped:(BOOL)clipped;
- (void)mouseHandler:(PTYMouseHandler *)handler sendFakeOtherMouseUp:(NSEvent *)event;
- (BOOL)mouseHandler:(PTYMouseHandler *)handler
    reportMouseEvent:(NSEventType)eventType
           modifiers:(NSUInteger)modifiers
              button:(MouseButtonNumber)button
          coordinate:(VT100GridCoord)coord
               point:(NSPoint)point
               event:(NSEvent *)event
               delta:(CGSize)delta
allowDragBeforeMouseDown:(BOOL)allowDragBeforeMouseDown
            testOnly:(BOOL)testOnly;
- (BOOL)mouseHandler:(PTYMouseHandler *)handler viewCoordIsReportable:(NSPoint)coord;
// Whether a program has enabled Kitty drag-and-drop offers. A cheap check used
// to gate the more expensive reportability test on the drag hot path.
- (BOOL)mouseHandlerHasKittyDragOffer:(PTYMouseHandler *)handler;
// If a program has enabled Kitty drag-and-drop offers, tell it a drag gesture
// started (so it can turn the drag into a drag-out) and return YES. Otherwise
// return NO.
- (BOOL)mouseHandler:(PTYMouseHandler *)handler
    reportKittyDragGestureWithEvent:(NSEvent *)event;
// A Kitty DnD drag gesture we offered ended without becoming a native drag
// (mouse released); forget the pending gesture so it cannot start a phantom drag.
- (void)mouseHandlerKittyDragGestureDidEnd:(PTYMouseHandler *)handler;
- (BOOL)mouseHandlerCanWriteToTTY:(PTYMouseHandler *)handler;
- (BOOL)mouseHandlerViewIsFirstResponder:(PTYMouseHandler *)mouseHandler;
- (BOOL)mouseHandlerShouldReportClicksAndDrags:(PTYMouseHandler *)mouseHandler;
- (BOOL)mouseHandlerShouldReportScroll:(PTYMouseHandler *)mouseHandler;
- (void)mouseHandlerJiggle:(PTYMouseHandler *)mouseHandler;
- (CGFloat)mouseHandler:(PTYMouseHandler *)mouseHandler accumulateScrollFromEvent:(NSEvent *)event;
- (void)mouseHandler:(PTYMouseHandler *)handler
          sendString:(NSString *)string
              latin1:(BOOL)forceLatin1;
- (void)mouseHandlerRemoveSelection:(PTYMouseHandler *)mouseHandler;
- (BOOL)mouseHandler:(PTYMouseHandler *)mouseHandler moveSelectionToPointInEvent:(NSEvent *)event;
- (BOOL)mouseHandler:(PTYMouseHandler *)mouseHandler moveSelectionToGridCoord:(VT100GridCoord)coord
           viewCoord:(NSPoint)locationInTextView;
- (NSString *)mouseHandler:(PTYMouseHandler *)mouseHandler
        stringForUpOrRight:(BOOL)upOrRight  // if NO, then down/left
                  vertical:(BOOL)vertical
                     flags:(NSEventModifierFlags)flags
                    latin1:(out BOOL *)forceLatin1;
- (BOOL)mouseHandlerShowingAlternateScreen:(PTYMouseHandler *)mouseHandler;
- (void)mouseHandlerWillDrag:(PTYMouseHandler *)mouseHandler;

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
           dragImage:(id<iTermImageInfoReading>)image
            forEvent:(NSEvent *)event;

- (NSString *)mouseHandlerSelectedText:(PTYMouseHandler *)mouseHandler;

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
            dragText:(NSString *)text
            forEvent:(NSEvent *)event;

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
dragSemanticHistoryWithEvent:(NSEvent *)event
               coord:(VT100GridCoord)coord;
- (void)mouseHandlerMakeKeyAndOrderFrontAndMakeFirstResponderAndActivateApp:(PTYMouseHandler *)sender;

- (id<iTermSwipeHandler>)mouseHandlerSwipeHandler:(PTYMouseHandler *)sender;
- (CGSize)mouseHandlerAccumulatedDelta:(PTYMouseHandler *)sender forEvent:(NSEvent *)event;
- (long long)mouseHandlerTotalScrollbackOverflow:(PTYMouseHandler *)sender;
- (void)mouseHandlerSetClickCoord:(VT100GridCoord)coord
                           button:(NSInteger)button
                            count:(NSInteger)count
                        modifiers:(NSEventModifierFlags)modifiers
                      sideEffects:(iTermClickSideEffects)sideEffects
                            state:(iTermMouseState)state;
- (BOOL)mouseHandlerAnyReportingModeEnabled:(PTYMouseHandler *)mouseHandler;
- (void)mouseHandlerRedraw:(PTYMouseHandler *)mouseHandler;
- (NSString * _Nullable)mouseHandler:(PTYMouseHandler *)mouseHandler blockIDOnLine:(int)line;
- (BOOL)mouseHandlerMouseDownAt:(NSPoint)locationInWindow;
- (BOOL)mouseHandlerMouseUp:(NSEvent *)event;
- (void)mouseHandler:(PTYMouseHandler *)sender handleCommandShiftClickAtCoord:(VT100GridCoord)coord;
- (BOOL)mouseHandlerInUnderlinedRangeForEvent:(nullable NSEvent *)event;
- (void)mouseHandlerCancelSingleClick:(PTYMouseHandler *)sender;

@end

@interface PTYMouseHandler : NSObject

@property (nonatomic, weak) id<PTYMouseHandlerDelegate> mouseDelegate;

// Number of fingers currently down (only valid if three finger click
// emulates middle button). This is directly set by the owner.
@property (nonatomic) int numTouches;
// Flag to make sure a Semantic History drag check is only one once per drag
@property (nonatomic, readonly) BOOL semanticHistoryDragged;
@property (nonatomic, readonly) BOOL terminalWantsMouseReports;
@property (nonatomic, readonly) BOOL wantsMouseMovementEvents;
@property (nonatomic, readonly) BOOL lastMouseDownRemovedSelection;

- (instancetype)initWithSelectionScrollHelper:(iTermSelectionScrollHelper *)selectionScrollHelper
              threeFingerTapGestureRecognizer:(ThreeFingerTapGestureRecognizer *)threeFingerTapGestureRecognizer
                    pointerControllerDelegate:(id<PointerControllerDelegate>)pointerControllerDelegate
    mouseReportingFrustrationDetectorDelegate:(id<iTermMouseReportingFrustrationDetectorDelegate>)mouseReportingFrustrationDetectorDelegate
NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

#pragma mark - Left mouse

- (void)mouseDown:(NSEvent *)event superCaller:(void (^)(void))superCaller;
- (BOOL)mouseDownImpl:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;

// Whether an undragged click ending with these modifiers and click count opens the link under it.
// firstMouse means the click also brought the window forward.
+ (BOOL)clickWillFollowLinkWithModifierFlags:(NSEventModifierFlags)flags
                                  clickCount:(NSInteger)clickCount
                                  firstMouse:(BOOL)firstMouse;

// Whether the click this mouse down begins will open the link under it, if not dragged.
- (BOOL)mouseDownWillFollowLink:(NSEvent *)event;
- (void)mouseDragged:(NSEvent *)event;

#pragma mark - Right mouse

- (void)rightMouseDown:(NSEvent *)event superCaller:(void (^)(void))superCaller;
- (void)rightMouseUp:(NSEvent *)event superCaller:(void (^)(void))superCaller reportable:(BOOL)reportable;
- (void)rightMouseDragged:(NSEvent *)event superCaller:(void (^)(void))superCaller;

#pragma mark - Other mouse

- (void)otherMouseUp:(NSEvent *)event superCaller:(void (^)(void))superCaller reportable:(BOOL)reportable;
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseDragged:(NSEvent *)event superCaller:(void (^)(void))superCaller;

#pragma mark - Responder

- (void)didResignFirstResponder;
- (void)didBecomeFirstResponder;

#pragma mark - Misc mouse

- (BOOL)scrollWheel:(NSEvent *)event pointInView:(NSPoint)point;
- (void)swipeWithEvent:(NSEvent *)event;
- (void)mouseMoved:(NSEvent *)event;
- (void)mouseEntered:(NSEvent *)event;
- (void)pressureChangeWithEvent:(NSEvent *)event;
- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent;

#pragma mark - Other APIs

- (void)performBlockWithThreeTouches:(void (^)(void))block;
- (BOOL)threeFingerTap:(NSEvent *)ev;
- (void)keyDown:(NSEvent *)event;
// Tells the handler about a key press that the text view took as a key
// equivalent, which AppKit therefore never sends to -keyDown:. Only the
// inference of an attempt to scroll in the alternate screen with the scroll
// wheel hears about it; nothing else that -keyDown: updates is changed.
- (void)keyDownTakenAsKeyEquivalent:(NSEvent *)event;
// Tells the handler that the terminal entered or left the alternate screen.
- (void)softAlternateScreenModeDidChangeTo:(BOOL)enabled;
- (void)selectionScrollWillStart;
- (void)didDragSemanticHistory;
- (BOOL)mouseReportingAllowedForEvent:(nullable NSEvent *)event;
- (void)didCopyToPasteboardWithControlSequence;
- (BOOL)wantsScrollWheelMomentumEvents;
- (BOOL)mouseEventIsReportable:(NSEvent *)event;

// A Kitty DnD program turned the offered drag gesture into a native OS drag.
// Synthesizes the mouse button-release report and clears the per-gesture state,
// since the real mouseUp will be swallowed by the drag session.
- (void)kittyDragDidBegin;

@end

NS_ASSUME_NONNULL_END
