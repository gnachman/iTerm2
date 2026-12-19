#import "PTYTextView+MouseHandler.h"
#import "PTYTextView.h"

#import "FileTransferManager.h"
#import "FontSizeEstimator.h"
#import "FutureMethods.h"
#import "FutureMethods.h"
#import "ITAddressBookMgr.h"
#import "MovePaneController.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSCharacterSet+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSFileManager+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSPasteboard+iTerm.h"
#import "NSSavePanel+iTerm.h"
#import "NSStringITerm.h"
#import "NSURL+iTerm.h"
#import "NSWindow+PSM.h"
#import "PTYMouseHandler.h"
#import "PTYNoteView.h"
#import "PTYNoteViewController.h"
#import "PTYScrollView.h"
#import "PTYTab.h"
#import "PTYTask.h"
#import "PTYTextView+ARC.h"
#import "PTYTextView+Private.h"
#import "PTYWindow.h"
#import "PasteboardHistory.h"
#import "PointerController.h"
#import "PointerPrefsController.h"
#import "RegexKitLite.h"
#import "SearchResult.h"
#import "SmartSelectionController.h"
#import "SolidColorView.h"
#import "ThreeFingerTapGestureRecognizer.h"
#import "ToastWindowController.h"
#import "VT100RemoteHost.h"
#import "VT100ScreenMark.h"
#import "WindowControllerInterface.h"
#import "charmaps.h"
#import "iTerm.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplicationDelegate.h"
#import "iTermBadgeLabel.h"
#import "iTermCPS.h"
#import "iTermColorMap.h"
#import "iTermCursorSlideAnimator.h"
#import "iTermController.h"
#import "iTermFindCursorView.h"
#import "iTermFindOnPageHelper.h"
#import "iTermFindPasteboard.h"
#import "iTermImageInfo.h"
#import "iTermKeyboardHandler.h"
#import "iTermLaunchServices.h"
#import "iTermMalloc.h"
#import "iTermMetalClipView.h"
#import "iTermMetalDisabling.h"
#import "iTermMouseCursor.h"
#import "iTermPreferences.h"
#import "iTermQuickLookController.h"
#import "iTermSecureKeyboardEntryController.h"
#import "iTermSelection.h"
#import "iTermSelectionScrollHelper.h"
#import "iTermShellHistoryController.h"
#import "iTermTextDrawingHelper.h"
#import "iTermLocatedString.h"
#import "iTermTextExtractor.h"
#import "iTermTextViewAccessibilityHelper.h"
#import "iTermURLActionHelper.h"
#import "iTermURLStore.h"
#import "iTermUserDefaults.h"
#import "iTermVirtualOffset.h"
#import "iTermWarning.h"
#import "iTermWebViewWrapperViewController.h"

#import <CoreServices/CoreServices.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <math.h>
#include <sys/time.h>

#import <WebKit/WebKit.h>

NSTimeInterval PTYTextViewHighlightLineAnimationDuration = 0.75;

NSNotificationName iTermPortholesDidChange = @"iTermPortholesDidChange";
NSNotificationName PTYTextViewWillChangeFontNotification = @"PTYTextViewWillChangeFontNotification";
NSNotificationName PTYTextViewSelectionDidChangeNotification = @"PTYTextViewSelectionDidChangeNotification";
const CGFloat PTYTextViewMarginClickGraceWidth = 2.0;

@interface iTermHighlightRowView: NSView<iTermMetalDisabling>
@end

@implementation iTermHighlightRowView
- (BOOL)viewDisablesMetal {
    return YES;
}
@end

@implementation iTermHighlightedRow

- (instancetype)initWithAbsoluteLineNumber:(long long)row success:(BOOL)success {
    self = [super init];
    if (self) {
        _absoluteLineNumber = row;
        _creationDate = [NSDate timeIntervalSinceReferenceDate];
        _success = success;
    }
    return self;
}

@end

@interface PTYTextView(PointerDelegate)<PointerControllerDelegate>
@end

@implementation PTYTextView {
    // The selection most recently set by an accessibility client, such as Voice Control selecting
    // a word to correct. Forgotten on the next keypress or insertion.
    BOOL _hasAccessibilitySelectedRange;
    VT100GridAbsCoordRange _accessibilitySelectedRange;

    // -refresh does not want to be reentrant.
    BOOL _inRefresh;

    // A cmd-opt-shift drag in a floating pane's text moves the float. Its drags and mouse-up go to
    // the move rather than the mouse handler.
    BOOL _movingFloatingPane;

    // geometry
    double _lineHeight;
    double _charWidth;

    // NSTextInputClient support

    NSDictionary *_markedTextAttributes;

    // blinking cursor
    NSTimeInterval _timeOfLastBlink;

    // Helps with "selection scroll"
    iTermSelectionScrollHelper *_selectionScrollHelper;

    // Helps drawing text and background.
    iTermTextDrawingHelper *_drawingHelper;

    // Whether the current drag entering our view was routed to a Kitty DnD
    // program. Latched at draggingEntered so a mid-drag Option press (or a program
    // toggling accept) cannot flip routing to the legacy paste/upload path and
    // strand the program.
    BOOL _kittyDragRoutedForCurrentDrag;

    // Last position that accessibility was read up to.
    int _lastAccessibilityCursorX;
    long long _lastAccessibiltyAbsoluteCursorY;

    // Stored cursor line for accessibility deletion detection.
    iTermLocatedString *_lastAccessibilityCursorLineLocatedString;

    // Tracks cursor Y from the previous refresh cycle (updated every cycle)
    // for detecting cursor-down movement that indicates new output.
    long long _accessibilityPreviousRefreshAbsY;
    // The absolute Y where output started (the cursor position before
    // the first downward move). nil means no output is pending.
    NSNumber *_accessibilityPendingOutputStartAbsY;
    // The cursor line string at the time output was first detected,
    // used to filter the command line from the announcement.
    NSString *_accessibilityPendingOutputCursorLineString;

    // Detects three finger taps (as opposed to clicks).
    ThreeFingerTapGestureRecognizer *threeFingerTapGestureRecognizer_;

    // Position of cursor last time we looked. Since the cursor might move around a lot between
    // calls to -updateDirtyRects without making any changes, we only redraw the old and new cursor
    // positions.
    VT100GridAbsCoord _previousCursorCoord;

    iTermSelection *_oldSelection;

    // Size of the documentVisibleRect when the badge was set.
    NSSize _badgeDocumentVisibleRectSize;

    // Show a background indicator when in broadcast input mode
    BOOL _showStripesWhenBroadcastingInput;

    iTermTextViewAccessibilityHelper *_accessibilityHelper;
    iTermBadgeLabel *_badgeLabel;

    NSMutableArray<iTermHighlightedRow *> *_highlightedRows;

    // Used to report scroll wheel mouse events.
    iTermScrollAccumulator *_scrollAccumulator;

    NSMutableArray<PTYNoteViewController *> *_notes;
    iTermScrollAccumulator *_horizontalScrollAccumulator;
    BOOL _cursorVisible;
    BOOL _haveVisibleBlock;

    NSTimer *_selectCommandTimer;

    iTermTerminalCopyButton *_hoverBlockCopyButton;
    iTermTerminalFoldBlockButton *_hoverBlockFoldButton;
    NSMutableArray<iTermTerminalButton *> *_buttons;

    // While drawing, -terminalButtons is called several times per frame and every call
    // walks the mark tree. Nothing it reads can change during a draw, so the first call
    // inside -performBlockWithFlickerFixerGrid: fills this and later calls reuse it.
    NSInteger _terminalButtonsCacheDepth;
    NSArray<iTermTerminalButton *> *_cachedTerminalButtons;

    NSRect _previousCursorFrame;
    BOOL _ignoreMomentumScroll;
    BOOL _haveTooltips;

    NSMutableData *_marginColorWidthBuffer;
    NSMutableData *_marginColorTwiceHeightBuffer;

    // Cursor slide animation (handles both legacy and Metal paths)
    iTermCursorSlideAnimator *_cursorSlideAnimator;
}


+ (NSSize)charSizeForFont:(NSFont *)aFont
        horizontalSpacing:(CGFloat)hspace
          verticalSpacing:(CGFloat)vspace {
    FontSizeEstimator* fse = [FontSizeEstimator fontSizeEstimatorForFont:aFont];
    NSSize size = [fse size];
    size.width = ceil(size.width);
    size.height = ceil(size.height + [aFont leading]);
    size.width = ceil(size.width * hspace);
    size.height = ceil(size.height * vspace);
    return size;
}

- (instancetype)initWithFrame:(NSRect)aRect {
    self = [super initWithFrame:aRect];
    if (self) {
        // This class has a complicated role.
        //
        // In the old days, it was responsible for drawing and input handling, like a normal view.
        // Then the Metal renderer was added. Input handling logic is complex. This class was made
        // alpha=0 when the Metal view was visible so that it could still receive mouse and keyboard and
        // first responder etc. calls but leave drawing to Metal in a view behind the scrollview.
        //
        // Then it became clear that drawing in this view is fundamentally flawed. That's because
        // almost everything is drawn in here. In particular, top and bottom margins. macOS really
        // wants to cleverly draw a bit above and below the view to optimize scrolling by a small
        // amount, but this is just impossible when you have margins like this view does. We can't
        // overlay views on top of it to hide text that should be obscured by the margins because
        // then transparent backgrounds would not work. The solution is akin to what we do with the
        // Metal view: create a new view that actually draws terminal contents and put it behind the
        // scrollview. Therefore, this view must never draw anything. The glue logic stays put
        // though since this has all the right state for drawing. When the "legacy view" (which
        // actually draws terminal contents when Metal is off) needs to draw it calls in to this
        // view, which performs a draw. Because this is a super-tall view (since it is the
        // scrollview's document view) the coordinate space in this view is different than in the
        // legacy view. The "virtual offset" concept was introduced: this is the difference in
        // coordinate space on the y axis. So the legacy view asks PTYTextView to be drawn in some
        // rect; PTYTextView asks iTermTextDrawingHelper to draw, and provides a virtual offset that
        // shifts all the draws down the Y axis until they will appear in the right place in the
        // legacy view.
        //
        // Virtual offsets are plumbed down to a very low level because I do not trust graphics
        // contexts to do translations. It might work; who knows? But I've been burned enough times
        // to know I want to keep control over this because debugging it will be horrible. So every
        // draw call (NSRectFill, etc.) does a last-second translation by the virtual offset.
        [super setAlphaValue:0];
        _drawingHelper = [[iTermTextDrawingHelper alloc] init];
        _drawingHelper.delegate = self;

        _cursorSlideAnimator = [[iTermCursorSlideAnimator alloc] init];
        _cursorSlideAnimator.delegate = self;

        [self updateMarkedTextAttributes];
        _cursorVisible = YES;
        _selection = [[iTermSelection alloc] init];
        _selection.delegate = self;
        _oldSelection = [_selection copy];
        _drawingHelper.underlinedRange =
            VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(-1, -1, -1, -1), 0, 0);
        _timeOfLastBlink = [NSDate timeIntervalSinceReferenceDate];

        // Register for drag and drop. Image types are included so a program
        // that accepts Kitty drag-and-drop image drops receives pure-image drags
        // (with no file URL or string).
        [self registerForDraggedTypes: @[
            NSPasteboardTypeFileURL,
            NSPasteboardTypeString,
            NSPasteboardTypePNG,
            NSPasteboardTypeTIFF ]];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(useBackgroundIndicatorChanged:)
                                                     name:kUseBackgroundPatternIndicatorChangedNotification
                                                   object:nil];
        [self useBackgroundIndicatorChanged:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(refreshTerminal:)
                                                     name:kRefreshTerminalNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidResignActive:)
                                                     name:NSApplicationDidResignActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(redrawTerminalsNotification:)
                                                     name:iTermChatDatabase.redrawTerminalsNotification
                                                   object:nil];

        _semanticHistoryController = [[iTermSemanticHistoryController alloc] init];
        _semanticHistoryController.delegate = self;

        _urlActionHelper = [[iTermURLActionHelper alloc] initWithSemanticHistoryController:_semanticHistoryController];
        _urlActionHelper.delegate = self;
        _contextMenuHelper = [[iTermTextViewContextMenuHelper alloc] initWithURLActionHelper:_urlActionHelper];
        _urlActionHelper.smartSelectionActionTarget = _contextMenuHelper;

        _fontTable = [[iTermFontTable alloc] init];

        DLog(@"Begin tracking touches in view %@", self);
        self.allowedTouchTypes = NSTouchTypeMaskIndirect;
        [self setWantsRestingTouches:YES];
        threeFingerTapGestureRecognizer_ =
            [[ThreeFingerTapGestureRecognizer alloc] initWithTarget:self
                                                           selector:@selector(threeFingerTap:)];

        [self viewDidChangeBackingProperties];
        _indicatorsHelper = [[iTermIndicatorsHelper alloc] init];
        _indicatorsHelper.delegate = self;

        _selectionScrollHelper = [[iTermSelectionScrollHelper alloc] init];
        _selectionScrollHelper.delegate = self;

        _findOnPageHelper = [[iTermFindOnPageHelper alloc] init];
        _findOnPageHelper.delegate = self;

        _accessibilityHelper = [[iTermTextViewAccessibilityHelper alloc] init];
        _accessibilityHelper.delegate = self;

        _badgeLabel = [[iTermBadgeLabel alloc] init];
        _badgeLabel.delegate = self;

        // A new view under a still pointer must not take focus from the pane that has it.
        [[iTermPaneFocusFollowsMouse shared] freeze];

        _scrollAccumulator = [[iTermScrollAccumulator alloc] init];

        _horizontalScrollAccumulator = [[iTermScrollAccumulator alloc] init];
        _horizontalScrollAccumulator.sensitivity = [iTermAdvancedSettingsModel horizontalScrollingSensitivity];
        _horizontalScrollAccumulator.isVertical = NO;

        _keyboardHandler = [[iTermKeyboardHandler alloc] init];
        _keyboardHandler.delegate = self;

        _mouseHandler =
        [[PTYMouseHandler alloc] initWithSelectionScrollHelper:_selectionScrollHelper
                               threeFingerTapGestureRecognizer:threeFingerTapGestureRecognizer_
                                     pointerControllerDelegate:self
                     mouseReportingFrustrationDetectorDelegate:self];
        _mouseHandler.mouseDelegate = self;
        _notes = [[NSMutableArray alloc] init];
        _portholes = [[NSMutableArray alloc] init];
        _trackingChildWindows = [[NSMutableArray alloc] init];
        _buttons = [[NSMutableArray alloc] init];
        [self initARC];
    }
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(accessibilityAnnounceNewOutputAfterSettle)
                                               object:nil];
    [_mouseHandler release];
    [_selection release];
    [_oldSelection release];
    [_smartSelectionRules release];

    [self removeAllTrackingAreas];
    if ([self isFindingCursor]) {
        [self.findCursorWindow close];
    }
    [_findCursorWindow release];

    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_colorMap release];

    [_fontTable release];

    [_markedTextAttributes release];

    [_semanticHistoryController release];

    [cursor_ release];
    [threeFingerTapGestureRecognizer_ disconnectTarget];
    [threeFingerTapGestureRecognizer_ release];

    _indicatorsHelper.delegate = nil;
    [_indicatorsHelper release];
    _selectionScrollHelper.delegate = nil;
    [_selectionScrollHelper release];
    _findOnPageHelper.delegate = nil;
    [_findOnPageHelper release];
    [_drawingHook release];
    _drawingHelper.delegate = nil;
    [_drawingHelper release];
    [_accessibilityHelper release];
    [_lastAccessibilityCursorLineLocatedString release];
    [_accessibilityPendingOutputStartAbsY release];
    [_accessibilityPendingOutputCursorLineString release];
    [_badgeLabel release];
    [_quickLookController close];
    [_quickLookController release];
    [_webQuickLook tearDown];
    [_webQuickLook release];
    [_contextMenuHelper release];
    // Stored with strong semantics by -installShellIntegration: in PTYTextView+ARC.m. Close it
    // first, as -viewDidMoveToWindow does, so its panel does not stay on screen without it.
    [(NSWindowController *)_shellIntegrationInstallerWindow close];
    [_shellIntegrationInstallerWindow release];
    [_highlightedRows release];
    [_scrollAccumulator release];
    [_horizontalScrollAccumulator release];
    _keyboardHandler.delegate = nil;
    [_keyboardHandler release];
    _urlActionHelper.delegate = nil;
    [_urlActionHelper release];
    [_indicatorMessagePopoverViewController release];
    [_notes release];
    [_lastUrlActionCanceler release];
    [_portholes release];
    [_portholesNeedUpdatesJoiner release];
    [_trackingChildWindows release];
    [_hoverBlockCopyButton release];
    [_hoverBlockFoldButton release];
    [_buttons release];
    [_cachedTerminalButtons release];
    [_selectCommandTimer invalidate];
    [_selectCommandTimer release];
    [_marginColorWidthBuffer release];
    [_marginColorTwiceHeightBuffer release];
    _cursorSlideAnimator.delegate = nil;
    [_cursorSlideAnimator release];

    [super dealloc];
}

- (void)setDataSource:(id<PTYTextViewDataSource>)dataSource {
    _dataSource = dataSource;
    if (dataSource) {
        [_colorMap autorelease];
        _colorMap = [_dataSource.colorMap retain];
    }
}

#pragma mark - NSObject

- (NSString *)description {
    return [NSString stringWithFormat:@"<PTYTextView: %p frame=%@ visibleRect=%@ dataSource=%@ delegate=%@ window=%@>",
            self,
            [NSValue valueWithRect:self.frame],
            [NSValue valueWithRect:[self visibleRect]],
            _dataSource,
            _delegate,
            self.window];
}

#pragma mark - NSResponder

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (self.enclosingScrollView.isHidden) {
        return NO;
    }
    if ([item action] == @selector(paste:)) {
        NSPasteboard *pboard = [NSPasteboard generalPasteboard];
        // Check if there is a string type on the pasteboard
        if ([pboard stringForType:NSPasteboardTypeString] != nil) {
            return YES;
        }
        if ([[[NSPasteboard generalPasteboard] pasteboardItems] anyWithBlock:^BOOL(NSPasteboardItem *item) {
            return [item stringForType:(NSString *)kUTTypeUTF8PlainText] != nil;
        }]) {
            return YES;
        }
        // Allow paste for non-text content (files, images)
        if ([iTermNonTextPasteHelper pasteboardHasNonTextContent]) {
            return YES;
        }
        return NO;
    }

    if ([item action] == @selector(pasteOptions:)) {
        NSPasteboard *pboard = [NSPasteboard generalPasteboard];
        return [[pboard pasteboardItems] count] > 0;
    }

    if ([item action ] == @selector(cut:)) {
        // Never allow cut.
        return NO;
    }
    if ([item action] == @selector(showHideNotes:)) {
        // With no annotations there is nothing to show or hide, so the item is disabled.
        item.state = [self anyAnnotationsAreVisible] ? NSControlStateValueOn : NSControlStateValueOff;
        return [self hasAnyAnnotations];
    }
    if ([item action] == @selector(toggleShowTimestamps:)) {
        switch ([self.delegate textviewTimestampsMode]) {
            case iTermTimestampsModeOverlap:
            case iTermTimestampsModeAdjacent:
                item.state = NSControlStateValueOn;
                break;
            case iTermTimestampsModeOff:
                item.state = NSControlStateValueOff;
                break;
            case iTermTimestampsModeHover:
                item.state = NSControlStateValueMixed;
                break;
        }
        return YES;
    }

    if ([item action]==@selector(saveDocumentAs:)) {
        return [self isAnyCharSelected];
    } else if ([item action] == @selector(selectAll:) ||
               [item action]==@selector(installShellIntegration:) ||
               ([item action] == @selector(print:) && [item tag] != 1)) {
        // We always validate the above commands
        return YES;
    }
    if ([item action]==@selector(performFindPanelAction:) && item.tag == NSFindPanelActionShowFindPanel) {
        return YES;
    }

    // NOTE: If you add more methods for copying also update ComposerTextView.
    if ([item action]==@selector(copy:) ||
        [item action]==@selector(copyWithStyles:) ||
        [item action]==@selector(copyWithControlSequences:)) {
        // These commands are allowed only if there is a selection.
        return [self canCopy];
    }
    if (([item action]==@selector(performFindPanelAction:) && item.tag == NSFindPanelActionSetFindString) ||
        ([item action]==@selector(print:) && [item tag] == 1)) { // print selection
        // These commands are allowed only if there is a selection.
        return [_selection hasSelection];
    } else if ([item action]==@selector(pasteSelection:)) {
        return [[iTermController sharedInstance] lastSelectionPromise] != nil && [[iTermController sharedInstance] lastSelectionPromise].maybeError == nil;
    } else if ([item action]==@selector(selectOutputOfLastCommand:)) {
        return [_delegate textViewCanSelectOutputOfLastCommand];
    } else if ([item action]==@selector(selectCurrentCommand:)) {
        return [_delegate textViewCanSelectCurrentCommand];
    } else if ([item action] == @selector(nextWorkgroupPeer:) ||
               [item action] == @selector(previousWorkgroupPeer:)) {
        return [_delegate textViewCanCycleWorkgroupPeer];
    }
    if ([item action] == @selector(pasteBase64Encoded:)) {
        return [[NSPasteboard generalPasteboard] hasReadableFirstFile];
    }
    if (item.action == @selector(bury:)) {
        // Disabled for synthetic sessions, where it doesn't work correctly, and for tmux floats.
        return [_delegate textViewCanBury];
    }
    if (item.action == @selector(terminalStateToggleAlternateScreen:) ||
        item.action == @selector(terminalStateToggleFocusReporting:) ||
        item.action == @selector(terminalStateToggleMouseReporting:) ||
        item.action == @selector(terminalStateTogglePasteBracketing:) ||
        item.action == @selector(terminalStateToggleApplicationCursor:) ||
        item.action == @selector(terminalStateToggleApplicationKeypad:) ||
        item.action == @selector(terminalToggleKeyboardMode:) ||
        item.action == @selector(terminalStateToggleLiteralMode:)) {
        item.state = [self.delegate textViewTerminalStateForMenuItem:item] ? NSControlStateValueOn : NSControlStateValueOff;
        return [self.delegate textViewCanToggleTerminalStateForMenuItem:item];
    }
    if (item.action == @selector(terminalStateSetEmulationLevel:)) {
        item.state = [self.delegate textViewTerminalStateEmulationLevel] == item.tag;
        return YES;
    }
    if (item.action == @selector(terminalStateReset:)) {
        return YES;
    }
    if (item.action == @selector(revealContentNavigationShortcuts:)) {
        return self.findOnPageHelper.searchResults.count > 0;
    }
    if (item.action == @selector(movePane:)) {
        return ([[MovePaneController sharedInstance] session] == nil &&
                ![self.delegate textViewIsLocked] &&
                ![self.delegate textViewWindowIsLayoutLocked]);
    }
    SEL theSel = [item action];
    if ([NSStringFromSelector(theSel) hasPrefix:@"contextMenuAction"]) {
        return YES;
    }
    return [self arcValidateMenuItem:item] || [self swiftValidateMenuItem:item];
}

- (BOOL)it_isTerminalResponder {
    return YES;
}

- (BOOL)resignFirstResponder {
    DLog(@"resign first responder: reset numTouches to 0");
    _mouseHandler.numTouches = 0;
    [_mouseHandler didResignFirstResponder];
    [_webQuickLook textViewResignedFirstResponder];
    [self placeFindCursorOnAutoHide];
    [_delegate textViewDidResignFirstResponder];
    DLog(@"resignFirstResponder %@", self);
    DLog(@"%@", [NSThread callStackSymbols]);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[iTermSecureKeyboardEntryController sharedInstance] update];
    });
    return YES;
}

- (BOOL)becomeFirstResponder {
    DLog(@"%@", [NSThread callStackSymbols]);
    [_mouseHandler didBecomeFirstResponder];
    [_webQuickLook textViewBecameFirstResponder];
    [_delegate textViewDidBecomeFirstResponder];
    DLog(@"becomeFirstResponder %@", self);
    DLog(@"%@", [NSThread callStackSymbols]);
    [[iTermSecureKeyboardEntryController sharedInstance] update];
    return YES;
}

- (BOOL)scrolledToBottom {
    return (([self visibleRect].origin.y + [self visibleRect].size.height - [self excess]) / _lineHeight ==
            [_dataSource numberOfLines]);
}

- (void)scrollLineUp:(id)sender {
    [self scrollBy:-[self.enclosingScrollView verticalLineScroll]];
}

- (void)scrollLineDown:(id)sender {
    [self scrollBy:[self.enclosingScrollView verticalLineScroll]];
}

- (void)scrollPageUp:(id)sender {
    [self scrollBy:-self.pageScrollHeight];
}

- (void)scrollPageDown:(id)sender {
    [self scrollBy:self.pageScrollHeight];
}

- (void)scrollHome {
    NSRect scrollRect;

    scrollRect = [self visibleRect];
    scrollRect.origin.y = 0;
    [self scrollRectToVisible:scrollRect];
}

- (void)scrollEnd {
    if ([_dataSource numberOfLines] <= 0) {
      return;
    }
    NSRect lastLine = [self visibleRect];
    lastLine.origin.y = (([_dataSource numberOfLines] - 1) * _lineHeight +
                         [self excess] +
                         _drawingHelper.numberOfIMELines * _lineHeight);
    lastLine.size.height = _lineHeight;
    if (!NSContainsRect(self.visibleRect, lastLine)) {
        [self scrollRectToVisible:lastLine];
    }
}

- (void)flagsChanged:(NSEvent *)theEvent {
    DLog(@"flagsChanged: cmd=%d opt=%d shift=%d ctrl=%d",
          !!(theEvent.it_modifierFlags & NSEventModifierFlagCommand),
          !!(theEvent.it_modifierFlags & NSEventModifierFlagOption),
          !!(theEvent.it_modifierFlags & NSEventModifierFlagShift),
          !!(theEvent.it_modifierFlags & NSEventModifierFlagControl));
    [_delegate textViewDidReceiveFlagsChangedEvent:theEvent];
    [self updateUnderlinedURLs:theEvent];
    [_webQuickLook flagsChanged:theEvent];
    if (!(theEvent.it_modifierFlags & NSEventModifierFlagCommand)) {
        // With Cmd down, updateUnderlinedURLs takes care of the pointer. Otherwise it may
        // return early, so update the pointer here. This makes Option (which bypasses mouse
        // reporting) swap the reporting pointer for a plain I-beam right away.
        if ([self updateCursor:theEvent action:nil]) {
            [self requestDelegateRedraw];
        }
    }
    NSString *string = [_keyboardHandler.keyMapper keyMapperStringForPreCocoaEvent:theEvent];
    if (string) {
        [_delegate insertText:string];
    }
    [super flagsChanged:theEvent];
}

#pragma mark - NSResponder Keyboard Input and Helpers

- (BOOL)performKeyEquivalent:(NSEvent *)theEvent {
    DLog(@"performKeyEquivalent self=%@ theEvent=%@", self, theEvent);
    // I disassembled performKeyEquivalent and it just calls
    // performKeyEquivalent on subviews. The only subviews of this view are
    // highlight views or annotation views. This will usually return NO.
    if ([super performKeyEquivalent:theEvent]) {
        DLog(@"super performed it");
        return YES;
    }
    if (@available(macOS 15, *)) {
        DLog(@"kPreferenceKeyAllowSymbolicHotKeys=%@", @([iTermPreferences boolForKey:kPreferenceKeyAllowSymbolicHotKeys]));
        if ([iTermPreferences boolForKey:kPreferenceKeyAllowSymbolicHotKeys] &&
            [iTermSymbolicHotkeys haveBoundKeyForKeycode:theEvent.keyCode modifiers:theEvent.it_modifierFlags]) {
            DLog(@"Return NO");
            return NO;
        }
    }
    if (self.window.firstResponder != self) {
        // Don't let it go to the key mapper if I'm not first responder. This
        // is probably a bug in macOS if you get here.
        return NO;
    }

    // Note: workgroup peer-switch and toolbar shortcuts used to be
    // dispatched here. They're now handled centrally in
    // -[iTermApplication handleKeypressInTerminalWindow:] so they fire
    // regardless of first responder.
    // During key-event replay (used by tests/modern-key-reporting-test.py) the
    // synthetic events are posted through NSApp.postEvent, so they reach here on
    // the "regular path" instead of being consumed by the terminal key handler.
    // If we forwarded them to the main menu, macOS 15+ window-tiling items would
    // claim them: those items match a bare Control-<key> because the Fn part of
    // the gesture is not in the key equivalent (the OS enforces Fn at the HID
    // layer, which a manual performKeyEquivalent: call bypasses). Replaying
    // Control-C would then match "Center" and move the window instead of reaching
    // the terminal. Skip the menu entirely while replaying so the event falls
    // through to the keyboard handler below. Note we must check the flag before
    // calling performKeyEquivalent:, since calling it is what triggers the tile.
    BOOL mainMenuHandled = NO;
#if DEBUG
    if (![iTermKeyEventReplayer isReplaying])
#endif
    {
        mainMenuHandled = [[NSApp mainMenu] performKeyEquivalent:theEvent];
    }
    if (mainMenuHandled) {
        // Originally I tried to detect when a key would be handled later by a
        // key equivalent by checking if Cmd is pressed, but that doesn't work
        // with the profoundly stupid macOS 15 window tiling shortcuts. They
        // cannot be detected because they misuse the Fn key (for example,
        // control-fn-left is a NSEvent with characters of Home while the key
        // equivalent is Left Arrow). We have to allow them to run, so this is
        // an attempt to handle menu key equivalents a little earlier than they
        // would normally be handled to allow them to work. It works in my
        // testing but only production will tell for sure if it's a bad idea.
        DLog(@"Main menu handled it");
        return YES;
    }
    if ([_keyboardHandler performKeyEquivalent:theEvent inputContext:self.inputContext]) {
        // AppKit does not call -keyDown: for an event that this method takes, so
        // the mouse handler hears about the key press here instead. It needs arrow
        // keys to decide whether the session should offer to make the scroll wheel
        // send arrow keys.
        [_mouseHandler keyDownTakenAsKeyEquivalent:theEvent];
        return YES;
    }

    // Backward compatibility hack for cmd-enter to toggle full screen now that the menu item normally
    // uses cmd-ctrl-F.
    const NSEventModifierFlags mask = (NSEventModifierFlagControl |
                                       NSEventModifierFlagCommand |
                                       NSEventModifierFlagShift |
                                       NSEventModifierFlagOption);
    if ([theEvent.charactersIgnoringModifiers isEqualToString:@"\r"] &&
        (theEvent.modifierFlags & mask) == NSEventModifierFlagCommand &&
        ![[[iTermApplication sharedApplication] delegate] toggleFullScreenHasCmdEnterShortcut]) {
        DLog(@"Perform backward-compatibility toggle fullscreen for cmd-enter on event %@", theEvent);
        [self.window toggleFullScreen:nil];
        return YES;
    }
    return NO;
}

- (void)keyDown:(NSEvent *)event {
    [_webQuickLook keyDown];
    _hasAccessibilitySelectedRange = NO;
    [_mouseHandler keyDown:event];
    [_keyboardHandler keyDown:event inputContext:self.inputContext];
}

- (void)keyUp:(NSEvent *)event {
    [self.delegate keyUp:event];
    [super keyUp:event];
}

- (BOOL)keyIsARepeat {
    return _keyboardHandler.keyIsARepeat;
}

#pragma mark - Scrolling Helpers

- (void)scrollBy:(CGFloat)deltaY {
    NSScrollView *scrollView = self.enclosingScrollView;
    NSRect rect = scrollView.documentVisibleRect;
    NSPoint point;
    point = rect.origin;
    point.y += deltaY;
    [scrollView.documentView scrollPoint:point];
}

- (CGFloat)pageScrollHeight {
    NSRect scrollRect = [self visibleRect];
    return scrollRect.size.height - [[self enclosingScrollView] verticalPageScroll];
}

- (long long)absoluteScrollPosition {
    NSRect visibleRect = [self visibleRect];
    long long localOffset = (visibleRect.origin.y + [iTermPreferences topBottomMargins]) / [self lineHeight];
    return localOffset + [_dataSource totalScrollbackOverflow];
}

- (void)scrollToAbsoluteOffset:(long long)absOff height:(int)height
{
    NSRect aFrame;
    aFrame.origin.x = 0;
    aFrame.origin.y = (absOff - [_dataSource totalScrollbackOverflow]) * _lineHeight - [iTermPreferences topBottomMargins];
    aFrame.size.width = [self frame].size.width;
    aFrame.size.height = _lineHeight * height;
    [self scrollRectToVisible: aFrame];
    [self cancelMomentumScroll];
    [self lockScroll];
}

- (BOOL)withRelativeCoord:(VT100GridAbsCoord)coord
                    block:(void (^ NS_NOESCAPE)(VT100GridCoord coord))block {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    if (coord.y < overflow) {
        return NO;
    }
    if (coord.y - overflow > INT_MAX) {
        return NO;
    }
    VT100GridCoord relative = VT100GridCoordMake(coord.x, coord.y - overflow);
    block(relative);
    return YES;
}

- (BOOL)withRelativeCoordRange:(VT100GridAbsCoordRange)range
                         block:(void (^ NS_NOESCAPE)(VT100GridCoordRange))block {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    VT100GridCoordRange relative = VT100GridCoordRangeFromAbsCoordRange(range, overflow);
    if (relative.start.x < 0) {
        return NO;
    }
    block(relative);
    return YES;
}

- (BOOL)withRelativeWindowedRange:(VT100GridAbsWindowedRange)range
                            block:(void (^ NS_NOESCAPE)(VT100GridWindowedRange))block {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    if (range.coordRange.start.y < overflow || range.coordRange.start.y - overflow > INT_MAX) {
        return NO;
    }
    if (range.coordRange.end.y < overflow || range.coordRange.end.y - overflow > INT_MAX){
        return NO;
    }
    VT100GridWindowedRange relative = VT100GridWindowedRangeFromAbsWindowedRange(range, overflow);
    block(relative);
    return YES;
}

- (void)scrollToSelection {
    if (![_selection hasSelection]) {
        return;
    }
    [self withRelativeCoordRange:[_selection spanningAbsRange] block:^(VT100GridCoordRange range) {
        NSRect aFrame;
        aFrame.origin.x = 0;
        aFrame.origin.y = range.start.y * _lineHeight - [iTermPreferences topBottomMargins];  // allow for top margin
        aFrame.size.width = [self frame].size.width;
        aFrame.size.height = (range.end.y - range.start.y + 1) * _lineHeight;
        [self cancelMomentumScroll];
        [self lockScroll];
        [self scrollRectToVisible:aFrame];
    }];
}

- (void)cancelMomentumScroll {
    _ignoreMomentumScroll = YES;
}

- (void)lockScroll {
    [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) setUserScroll:YES];
}

- (void)_scrollToLine:(int)line {
    NSRect aFrame;
    aFrame.origin.x = 0;
    aFrame.origin.y = line * _lineHeight;
    aFrame.size.width = [self frame].size.width;
    aFrame.size.height = _lineHeight;
    [self scrollRectToVisible:aFrame];
}

- (void)scrollToCenterLine:(int)line {
    NSRect visible = [self visibleRect];
    int visibleLines = (visible.size.height - [iTermPreferences topBottomMargins] * 2) / _lineHeight;
    int lineMargin = (visibleLines - 1) / 2;
    double margin = lineMargin * _lineHeight;

    NSRect aFrame;
    aFrame.origin.x = 0;
    aFrame.origin.y = MAX(0, line * _lineHeight - margin);
    aFrame.size.width = [self frame].size.width;
    aFrame.size.height = margin * 2 + _lineHeight;
    double end = aFrame.origin.y + aFrame.size.height;
    NSRect total = [self frame];
    if (end > total.size.height) {
        double err = end - total.size.height;
        aFrame.size.height -= err;
    }
    [self scrollRectToVisible:aFrame];
}

- (void)scrollLineToTop:(int)line {
    const NSRect visible = [self visibleRect];
    const CGFloat topMargin = [iTermPreferences topBottomMargins];

    NSRect aFrame;
    aFrame.origin.x = 0;
    aFrame.origin.y = MAX(0, line * _lineHeight - topMargin);
    aFrame.size.width = [self frame].size.width;
    aFrame.size.height = visible.size.height;
    const CGFloat end = aFrame.origin.y + aFrame.size.height;
    const NSRect total = [self frame];
    if (end > total.size.height) {
        const CGFloat err = end - total.size.height;
        aFrame.origin.y = MAX(0, aFrame.origin.y - err);
    }
    [self scrollRectToVisible:aFrame];
}

- (NSRange)visibleRelativeRange {
    NSRect visibleRect = [[self enclosingScrollView] documentVisibleRect];
    
    // Guard against invalid line height
    if (_lineHeight < 1) {
        return NSMakeRange(NSNotFound, 0);
    }
    
    // Use safe division to avoid overflow/underflow
    BOOL ok = NO;
    const NSInteger firstVisibleLine = iTermSafeDivisionToInteger(visibleRect.origin.y, _lineHeight, &ok);
    if (!ok || firstVisibleLine < 0) {
        return NSMakeRange(NSNotFound, 0);
    }
    
    const NSInteger height = [_dataSource height];
    ITAssertWithMessage(firstVisibleLine < NSIntegerMax - height, @"Addition would overflow: %@ + %@", @(firstVisibleLine), @(height));
    const NSInteger lastVisibleLine = firstVisibleLine + height;
    
    // Ensure the length is non-negative
    const NSInteger length = MAX(0, lastVisibleLine - firstVisibleLine);
    
    const NSRange currentlyVisibleRange = NSMakeRange(firstVisibleLine, length);
    return currentlyVisibleRange;
}

- (NSRange)visibleAbsoluteRangeIncludingOffscreenCommandLineIfVisible:(BOOL)includeOffscreenCommandLine {
    const NSRange relativeRange = [self visibleRelativeRange];
    if (relativeRange.location == NSNotFound) {
        return NSMakeRange(NSNotFound, 0);
    }
    NSRange range = relativeRange;
    range.location += _dataSource.totalScrollbackOverflow;
    if (includeOffscreenCommandLine) {
        return range;
    }
    const int topBottomMargin = [iTermPreferences topBottomMargins];
    if (![_delegate textViewShouldShowOffscreenCommandLineAt:relativeRange.location]) {
        return range;
    }
    if (self.enclosingScrollView.contentView.bounds.origin.y <= topBottomMargin) {
        return range;
    }
    iTermOffscreenCommandLine *offscreenCommandLine = [self.dataSource offscreenCommandLineBefore:range.location - _dataSource.totalScrollbackOverflow];
    if (!offscreenCommandLine) {
        return range;
    }
    const NSRect visibleRect = [self adjustedDocumentVisibleRectIncludingTopMargin:NO];
    const NSRect frame = [iTermTextDrawingHelper offscreenCommandLineFrameForVisibleRect:visibleRect
                                                                                cellSize:NSMakeSize(_charWidth, _lineHeight)
                                                                                gridSize:VT100GridSizeMake(_dataSource.width, _dataSource.height)];
    const int numLines = ceil(frame.size.height / _lineHeight);
    if (range.length <= numLines) {
        return NSMakeRange(range.location, 0);
    }
    return NSMakeRange(range.location + numLines, range.length - numLines);
}

- (void)scrollLineNumberRangeIntoView:(VT100GridRange)range {
    const NSRange desiredRange = NSMakeRange(range.location, range.length);
    const NSRange currentlyVisibleRange = [self visibleRelativeRange];
    if (currentlyVisibleRange.location == NSNotFound) {
        return;
    }
    if (NSIntersectionRange(desiredRange, currentlyVisibleRange).length == MIN(desiredRange.length, currentlyVisibleRange.length)) {
      // Already visible
      return;
    }
    if (range.length < [_dataSource height]) {
        [self scrollToCenterLine:range.location + range.length / 2];
    } else {
        const VT100GridRange rangeOfVisibleLines = [self rangeOfVisibleLines];
        const int currentBottomLine = rangeOfVisibleLines.location + rangeOfVisibleLines.length;
        const int desiredBottomLine = range.length + range.location;
        const int dy = desiredBottomLine - currentBottomLine;
        [self scrollBy:[self.enclosingScrollView verticalLineScroll] * dy];
    }
    [self cancelMomentumScroll];
    [self lockScroll];
}

- (void)scrollLineNumberRangeToTop:(VT100GridRange)range {
    const NSRange currentlyVisibleRange = [self visibleRelativeRange];
    if (currentlyVisibleRange.location == NSNotFound) {
        return;
    }
    if (currentlyVisibleRange.location == range.location) {
        // Already at top
        return;
    }
    [self scrollLineToTop:range.location];
    [self cancelMomentumScroll];
    [self lockScroll];
}

#pragma mark - NSView

// Overrides an NSView method.
- (NSRect)adjustScroll:(NSRect)proposedVisibleRect {
    proposedVisibleRect.origin.y = (int)(proposedVisibleRect.origin.y / _lineHeight + 0.5) * _lineHeight;
    return proposedVisibleRect;
}

// For Metal
- (void)requestDelegateRedraw {
    // An empty rect is a sentinel telling the delegate to invalidate the entire renderer view.
    [_delegate textViewNeedsDisplayInRect:NSZeroRect];
}

- (void)requestDelegateRedrawInRect:(NSRect)rect {
    DLog(@"-[PTYTextView requestDelegateRedrawInRect:%@]", NSStringFromRect(rect));
    if (NSIsEmptyRect(rect)) {
        [self requestDelegateRedraw];
        return;
    }
    // Translate from PTYTextView coordinates to the legacy renderer view's coordinates.
    rect.origin.y -= [self virtualOffset];
    [_delegate textViewNeedsDisplayInRect:rect];
}

- (void)removeAllTrackingAreas {
    while (self.trackingAreas.count) {
        [self removeTrackingArea:self.trackingAreas[0]];
    }
}

- (void)viewDidChangeBackingProperties {
    CGFloat scale = [[[self window] screen] backingScaleFactor];
    BOOL isRetina = scale > 1;
    [self setDrawingHelperIsRetina:isRetina];
}

- (void)setDrawingHelperIsRetina:(BOOL)isRetina {
    _drawingHelper.antiAliasedShift = isRetina ? 0.5 : 0;
    _drawingHelper.isRetina = isRetina;
}

- (void)viewWillMoveToWindow:(NSWindow *)win {
    [_webQuickLook viewWillMoveToWindow:win];
    if (!win && [self window]) {
        [self removeAllTrackingAreas];
    }
    [super viewWillMoveToWindow:win];
}

// TODO: Not sure if this is used.
- (BOOL)shouldDrawInsertionPoint {
    return NO;
}

- (BOOL)isFlipped {
    return YES;
}

- (BOOL)isOpaque {
    return NO;
}

- (void)setFrameSize:(NSSize)newSize {
    DLog(@"Set frame size to %@ from\n%@",
          NSStringFromSize(newSize),
          [NSThread callStackSymbols]);
    [super setFrameSize:newSize];
    [self recomputeBadgeLabel];
    [self updatePortholeFrames];
}

#pragma mark Set Needs Display Helpers

- (void)setNeedsDisplayOnLine:(int)line {
    // The halo extends the dirty rect by one line on each side so that descenders spilling out
    // of line N into N+1 (and ascenders spilling out of line N into N-1) are not clipped away,
    // and so any leftover spill from the previous frame's glyph in those regions is repainted.
    const NSRect rect = NSMakeRect(0,
                                   line * _lineHeight,
                                   self.frame.size.width,
                                   _lineHeight);
    [self requestDelegateRedrawInRect:[self rectWithHalo:rect]];
}

- (void)setNeedsDisplayOnLine:(int)y inRange:(VT100GridRange)range {
    // Dirty tracking is per-line; the range is ignored. The drawing helper widens its draw
    // region for ligatures and oversize glyphs, so a tight one-row dirty rect is correct.
    [self setNeedsDisplayOnLine:y];
}

- (void)invalidateInputMethodEditorRect {
    if ([_dataSource width] == 0) {
        return;
    }
    iTermMarkedTextLayout *layout = [self currentMarkedTextLayout];
    if (!layout || layout.firstRow > layout.lastRow) {
        // Composition cleared. Erase the entire previous footprint.
        _lastInvalidatedIMERect = NSZeroRect;
        [self requestDelegateRedraw];
        return;
    }
    const int width = [_dataSource width];
    // The IME is always drawn at the cursor's natural row in PTYTextView coords.
    // _drawingHelper.numberOfIMELines enlarges PTYTextView's frame downward (see
    // -desiredHeight) and bumps -virtualOffset (PTYTextView.m near 1552) so the
    // IME appears higher in the legacy viewport when it would otherwise overflow
    // the bottom of the grid — it does not change the IME's PTYTextView origin.
    // The rows come from the same layout the renderers use, so they account for
    // wrapping, double-width characters, and DECDWL rows, and can extend below
    // numberOfLines * _lineHeight into the extra IME headroom.
    const int cursorRow = [_dataSource cursorY] - 1 + [_dataSource numberOfLines] - [_dataSource height];
    const int topRow = MIN(cursorRow, layout.firstRow);
    const int imeLines = MAX(cursorRow, layout.lastRow) - topRow + 1;
    const NSRect imeRect = NSMakeRect([iTermPreferences sideMargins],
                                      topRow * _lineHeight,
                                      width * _charWidth,
                                      imeLines * _lineHeight);
    // If the new footprint doesn't fully contain the previous one, old IME
    // glyphs could be left rendered outside the new rect — e.g. backspacing a
    // multi-row composition down to fewer rows, or the cursor moving to a new
    // origin while length stays the same or grows. Fall back to a full redraw
    // in those cases. NSContainsRect returns NO when the inner rect is empty,
    // so explicitly take the partial-rect path on the first call after a clear
    // (there's no prior content that could need erasing).
    const NSRect priorRect = _lastInvalidatedIMERect;
    _lastInvalidatedIMERect = imeRect;
    if (!NSIsEmptyRect(priorRect) && !NSContainsRect(imeRect, priorRect)) {
        [self requestDelegateRedraw];
        return;
    }
    [self requestDelegateRedrawInRect:[self rectWithHalo:imeRect]];
}

- (void)viewDidMoveToWindow {
    DLog(@"View %@ did move to window %@\n%@", self, self.window, [NSThread callStackSymbols]);
    // If you change tabs while dragging you never get a mouseUp. Issue 8350.
    [_selection endLiveSelection];
    if (self.window == nil) {
        // Only the panel goes away. The installer stays, so what it is still doing in the session
        // (finishing a step, exiting helper shells) goes on, and the next install takes it over
        // in -installShellIntegration:, which replaces and releases it.
        [(NSWindowController *)_shellIntegrationInstallerWindow close];
    }
    [super viewDidMoveToWindow];
}

#pragma mark - NSView Mouse-Related Overrides

- (BOOL)wantsScrollEventsForSwipeTrackingOnAxis:(NSEventGestureAxis)axis {
    return (axis == NSEventGestureAxisHorizontal) ? YES : NO;
}

static NSString *iTermStringForEventPhase(NSEventPhase eventPhase) {
    NSMutableArray<NSString *> *phase = [NSMutableArray array];
    if (eventPhase & NSEventPhaseBegan) {
        [phase addObject:@"Began"];
    }
    if (eventPhase & NSEventPhaseEnded) {
        [phase addObject:@"Ended"];
    }
    if (eventPhase & NSEventPhaseChanged) {
        [phase addObject:@"Changed"];
    }
    if (eventPhase & NSEventPhaseCancelled) {
        [phase addObject:@"Cancelled"];
    }
    if (eventPhase & NSEventPhaseStationary) {
        [phase addObject:@"Stationary"];
    }
    if (eventPhase & NSEventPhaseMayBegin) {
        [phase addObject:@"MayBegin"];
    }
    if (!phase.count) {
        [phase addObject:@"None"];
    }
    return [phase componentsJoinedByString:@"|"];
}

- (void)scrollWheel:(NSEvent *)event {
    [_webQuickLook scrolled];
    DLog(@"scrollWheel: momentumPhase=%@, eventPhase=%@, _ignoreMomentumScroll=%@",
          iTermStringForEventPhase(event.momentumPhase), iTermStringForEventPhase(event.phase), @(_ignoreMomentumScroll));
    if (_ignoreMomentumScroll && event.momentumPhase == NSEventPhaseChanged && event.phase == NSEventPhaseNone) {
        DLog(@"  ignore");
        return;
    }
    _ignoreMomentumScroll = NO;
    DLog(@"scrollWheel:%@", event);
    const NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    if ([_mouseHandler scrollWheel:event pointInView:point]) {
        [super scrollWheel:event];
    }
}

- (void)mouseDown:(NSEvent *)event {
    if ([self dragWindowIfMouseDownInMargin:event]) {
        return;
    }
    [_webQuickLook mouseDownFollowingLink:[_mouseHandler mouseDownWillFollowLink:event]];
    [_selectCommandTimer invalidate];
    [_selectCommandTimer release];
    _selectCommandTimer = nil;
    
    [self.delegate textViewWillHandleMouseDown:event];
    [_mouseHandler mouseDown:event superCaller:^{ [super mouseDown:event]; }];
}

- (BOOL)mouseDownImpl:(NSEvent *)event {
    return [_mouseHandler mouseDownImpl:event];
}

- (void)mouseUp:(NSEvent *)event {
    if (_movingFloatingPane) {
        _movingFloatingPane = NO;
        [_delegate textViewFloatingPaneMoveMouseUp:event];
        return;
    }
    [_mouseHandler mouseUp:event];
}

- (BOOL)wantsMouseMovementEvents {
    const NSEventModifierFlags flags = [[iTermApplication sharedApplication] it_modifierFlags];
    const BOOL commandPressed = (flags & NSEventModifierFlagCommand) != 0;
    if (commandPressed) {
        DLog(@"cmd pressed so track mouse moved");
        return YES;
    }
    if ([self hasUnderline]) {
        DLog(@"have underline so track mouse moved");
        return YES;
    }
    if (_haveVisibleBlock) {
        DLog(@"Have visible blocks");
        return YES;
    }
    if ([self hasTerminalButtons]) {
        DLog(@"Have terminal buttons");
        return YES;
    }
    if (_webQuickLook.wantsMouseMovementEvents) {
        DLog(@"Quick Look on hover is on");
        return YES;
    }
    return [_mouseHandler wantsMouseMovementEvents] || [self hasTerminalButtons];
}

- (BOOL)hasTerminalButtons {
    return _buttons.count > 0 || _hoverBlockCopyButton != nil || _hoverBlockFoldButton != nil;
}

- (BOOL)mouseIsOverButtonInEvent:(NSEvent *)event {
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    DLog(@"%@", NSStringFromPoint(point));
    NSArray<iTermTerminalButton *> *buttons = _buttons;
    if (_hoverBlockFoldButton) {
        buttons = [buttons arrayByAddingObject:_hoverBlockFoldButton];
    }
    if (_hoverBlockCopyButton) {
        buttons = [buttons arrayByAddingObject:_hoverBlockCopyButton];
    }
    DLog(@"Mouse at %@", NSStringFromPoint(point));
    // Check direct button hits
    BOOL directHit = [buttons anyWithBlock:^BOOL(iTermTerminalButton *button) {
        DLog(@"Button %@ at %@", button, NSStringFromRect(button.desiredFrame));
        return NSPointInRect(point, button.desiredFrame);
    }];
    if (directHit) {
        return YES;
    }
    // Also check pill container areas
    return [self buttonInPillContainerAtPoint:point] != nil;
}

// Whether a click here folds a block: the mouse-up handler folds when the click is in the left margin
// on a line of a foldable block.
- (BOOL)mouseIsOverBlockFoldIndicatorInEvent:(NSEvent *)event {
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (point.x < 0 || point.x >= [iTermPreferences sideMargins] + PTYTextViewMarginClickGraceWidth) {
        return NO;
    }
    const int line = [self coordForPoint:point allowRightMarginOverflow:NO].y;
    return line >= 0 && [self foldableBlockIDOnLine:line] != nil;
}

// Find the button that should handle a click at the given point if it's within a pill container
- (iTermTerminalButton *)buttonInPillContainerAtPoint:(NSPoint)point {
    NSArray<iTermButtonPillInfo *> *pillInfos = [_drawingHelper buttonPillInfos];
    for (iTermButtonPillInfo *pillInfo in pillInfos) {
        // Expand the hit test rect vertically to cover the full button area
        // The visual pill rect may be smaller for alignment purposes
        NSRect hitTestRect = NSInsetRect(pillInfo.rect, 0, -4);
        if (!NSPointInRect(point, hitTestRect)) {
            continue;
        }
        // Point is in this pill container. Find the appropriate button based on x position.
        NSArray<iTermTerminalButton *> *buttons = pillInfo.buttons;
        if (buttons.count == 0) {
            continue;
        }
        if (buttons.count == 1) {
            return buttons.firstObject;
        }
        // Find which button region contains this x coordinate using divider positions
        CGFloat relativeX = point.x - pillInfo.rect.origin.x;
        NSArray<NSNumber *> *dividers = pillInfo.dividerXPositions;
        for (NSUInteger i = 0; i < dividers.count; i++) {
            if (relativeX < dividers[i].doubleValue) {
                return buttons[i];
            }
        }
        // Past all dividers, return the last button
        return buttons.lastObject;
    }
    return nil;
}

// If this changes also update -wantsMouseMovementEvents.
- (void)mouseMoved:(NSEvent *)event {
    DLog(@"mouseMoved:%@", event);
    [self updateUnderlinedURLs:event];
    [self updateButtonHover:event.locationInWindow pressed:!!([NSEvent pressedMouseButtons] & 1)];
    [self updateCursor:event];
    [_mouseHandler mouseMoved:event];
    [_webQuickLook mouseMoved:event];
}

- (void)mouseDragged:(NSEvent *)event {
    if (_movingFloatingPane) {
        [_delegate textViewFloatingPaneMoveMouseDragged:event];
        return;
    }
    [self updateButtonHover:event.locationInWindow pressed:YES];
    [_mouseHandler mouseDragged:event];
}

- (void)rightMouseDown:(NSEvent *)event {
    [_webQuickLook mouseDownFollowingLink:NO];
    [_mouseHandler rightMouseDown:event
                      superCaller:^{ [super rightMouseDown:event]; }];
}

- (void)rightMouseUp:(NSEvent *)event {
    [_mouseHandler rightMouseUp:event superCaller:^{ [super rightMouseUp:event]; } reportable:[_mouseHandler mouseEventIsReportable:event]];
}

- (void)rightMouseDragged:(NSEvent *)event {
    [_mouseHandler rightMouseDragged:event
                         superCaller:^{ [super rightMouseDragged:event]; }];
}

- (void)otherMouseDown:(NSEvent *)event {
    [_webQuickLook mouseDownFollowingLink:NO];
    [_mouseHandler otherMouseDown:event];
}

- (void)otherMouseUp:(NSEvent *)event {
    [_mouseHandler otherMouseUp:event
                    superCaller:^{ [super otherMouseUp:event]; }
                     reportable:[_mouseHandler mouseEventIsReportable:event]];
}

- (void)otherMouseDragged:(NSEvent *)event {
    [_mouseHandler otherMouseDragged:event
                         superCaller:^{ [super otherMouseDragged:event]; }];
}

- (void)touchesBeganWithEvent:(NSEvent *)ev {
    _mouseHandler.numTouches = [[ev touchesMatchingPhase:NSTouchPhaseBegan | NSTouchPhaseStationary
                                                  inView:self] count];
    DLog(@"%@ Begin touch. numTouches_ -> %d", self, _mouseHandler.numTouches);
    [threeFingerTapGestureRecognizer_ touchesBeganWithEvent:ev];
}

- (void)touchesEndedWithEvent:(NSEvent *)ev {
    _mouseHandler.numTouches = [[ev touchesMatchingPhase:NSTouchPhaseStationary
                                                  inView:self] count];
    DLog(@"%@ End touch. numTouches_ -> %d", self, _mouseHandler.numTouches);
    [threeFingerTapGestureRecognizer_ touchesEndedWithEvent:ev];
}

- (void)touchesMovedWithEvent:(NSEvent *)event {
    DLog(@"%@ Move touch.", self);
    [threeFingerTapGestureRecognizer_ touchesMovedWithEvent:event];
}
- (void)touchesCancelledWithEvent:(NSEvent *)event {
    _mouseHandler.numTouches = 0;
    DLog(@"%@ Cancel touch. numTouches_ -> %d", self, _mouseHandler.numTouches);
    [threeFingerTapGestureRecognizer_ touchesCancelledWithEvent:event];
}

- (void)swipeWithEvent:(NSEvent *)event {
    [_mouseHandler swipeWithEvent:event];
}

- (void)pressureChangeWithEvent:(NSEvent *)event {
    [_mouseHandler pressureChangeWithEvent:event];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent {
    return [_mouseHandler acceptsFirstMouse:theEvent];
}

- (void)mouseExited:(NSEvent *)event {
    DLog(@"Mouse exited %@", self);
    [self updateUnderlinedURLs:event];

    [_hoverBlockCopyButton autorelease];
    _hoverBlockCopyButton = nil;
    [_hoverBlockFoldButton autorelease];
    _hoverBlockFoldButton = nil;
    if (_indicatorsHelper.suppressedTopRightIdentifiers.count > 0) {
        _indicatorsHelper.suppressedTopRightIdentifiers = nil;
        [self requestDelegateRedraw];
    }
    [_delegate textViewShowHoverURL:nil
                             anchor:VT100GridWindowedRangeMake(VT100GridCoordRangeMake(-1, -1, -1, -1), -1, -1)];
    // Leaving the view may mean the pointer left the hovered link for good.
    [_webQuickLook mouseMoved:event];
}

- (void)mouseEntered:(NSEvent *)event {
    DLog(@"Mouse entered %@", self);
    [_mouseHandler mouseEntered:event];
    [self updateUnderlinedURLs:event];
}

#pragma mark - NSView Mouse Helpers

- (void)sendFakeThreeFingerClickDown:(BOOL)isDown basedOnEvent:(NSEvent *)event {
    NSEvent *fakeEvent = isDown ? [event mouseDownEventFromGesture] : [event mouseUpEventFromGesture];

    [_mouseHandler performBlockWithThreeTouches:^{
        if (isDown) {
            DLog(@"Emulate three finger click down");
            [self mouseDown:fakeEvent];
            DLog(@"Returned from mouseDown");
        } else {
            DLog(@"Emulate three finger click up");
            [self mouseUp:fakeEvent];
            DLog(@"Returned from mouseDown");
        }
    }];
}

- (void)threeFingerTap:(NSEvent *)ev {
    if (![_mouseHandler threeFingerTap:ev]) {
        [self sendFakeThreeFingerClickDown:YES basedOnEvent:ev];
        [self sendFakeThreeFingerClickDown:NO basedOnEvent:ev];
    }
}

- (BOOL)it_wantsScrollWheelMomentumEvents {
    return [_mouseHandler wantsScrollWheelMomentumEvents];
}

- (void)it_scrollWheelMomentum:(NSEvent *)event {
    DLog(@"Scroll wheel momentum event!");
    [self scrollWheel:event];
}

#pragma mark - NSView Drawing

// We don't draw exactly the document visible rect because there could be scrollback overflow
// accumulated between the last call to -refresh and when it's time to draw. If `userScroll` is
// on then we want to draw the rect you have scrolled to in order to keep it from bouncing around.
// Note also that this excludes the top margin.
- (NSRect)adjustedDocumentVisibleRect {
    return [self adjustedDocumentVisibleRectIncludingTopMargin:NO];
}

- (NSRect)adjustedDocumentVisibleRectIncludingTopMargin:(BOOL)includeTopMargin {
    const BOOL userScroll = [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) userScroll];
    if (!userScroll) {
        const NSRect result = [self bottommostRectExcludingTopMargin:!includeTopMargin];
        DLog(@"User scroll is off so return bottommost rect of %@", NSStringFromRect(result));
        return result;
    }
    const NSRect documentVisibleRect = self.enclosingScrollView.documentVisibleRect;
    const int overflow = [_dataSource scrollbackOverflow];
    const int firstRow = MAX(0, documentVisibleRect.origin.y / _lineHeight - overflow) + _drawingHelper.numberOfIMELines;
    const NSRect result = [self visibleRectExcludingTopMargin:!includeTopMargin
                                                startingAtRow:firstRow];
    DLog(@"adjustedDocumentVisibleRect is %@", NSStringFromRect(result));
    return result;
}

- (CGFloat)virtualOffset {
    const BOOL userScroll = [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) userScroll];
    if (userScroll) {
        const NSRect rectToDraw = [self textDrawingHelperVisibleRectExcludingTopMargin];
        DLog(@"rectToDraw=%@", NSStringFromRect(rectToDraw));
        const CGFloat virtualOffset = NSMinY(rectToDraw) - [iTermPreferences topBottomMargins];
        DLog(@"Draw document visible rect. virtualOffset=%@", @(virtualOffset));
        return virtualOffset;
    }
    // The documentVisibleRect could be wrong if we got more input since -refresh was last
    // called. Force the last lines to be drawn so the screen doesn't appear to jump as in issue
    // 9676.
    const int height = _dataSource.height;
    const CGFloat virtualOffset = (_dataSource.numberOfLines - height + _drawingHelper.numberOfIMELines) * _lineHeight - [iTermPreferences topBottomMargins];
    DLog(@"Force draw last rows. numberOfLines=%@ height=%@ lineHeight=%@ bottomMargins=%@ -> virtualOffset=%@",
         @(_dataSource.numberOfLines), @(height), @(_lineHeight), @([iTermPreferences topBottomMargins]), @(virtualOffset));
    return virtualOffset;
}

- (BOOL)shouldSmoothSlideFrom:(NSRect)from to:(NSRect)to {
    // Only for horizontal moves on same line
    if (fabs(from.origin.y - to.origin.y) > 1.0) {
        return NO;
    }
    // Only for moves within the configured maximum number of cells
    const CGFloat dx = fabs(to.origin.x - from.origin.x);
    const CGFloat cellWidth = self.charWidth;
    const int maxCells = [iTermAdvancedSettingsModel cursorSlideAnimationMaxCells];
    return dx > 0 && dx <= cellWidth * (maxCells + 0.5);  // Allow small tolerance
}

// The smear exists so your eye can follow the cursor after a jump you caused. A
// program that redraws the screen on its own, like top, moves the cursor just as
// far without any input, and a frame drawn in the middle of that redraw would
// smear a streak across the screen. So only animate shortly after user input.
// This gate varies from frame to frame, so it only decides whether to start an
// animation, never whether to track the cursor. Issue 13034.
- (BOOL)smearGateIsOpen {
    if (self.animateMovementOnlyInInteractiveApps && !self.delegate.textViewInInteractiveApplication) {
        DLog(@"Not in interactive app");
        return NO;
    }
    const NSTimeInterval sinceInput = [self.delegate textViewTimeSinceLastUserInput];
    if (sinceInput > [iTermAdvancedSettingsModel cursorAnimationInputWindow]) {
        DLog(@"No user input in the last %0.2f seconds", sinceInput);
        return NO;
    }
    return YES;
}

- (void)smearCursorIfNeededWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper {
    [self smearCursorIfNeededWithDrawingHelper:drawingHelper
                                    legacyView:nil
                        startedLegacyAnimation:NULL];
}

// Returns YES via startedLegacyAnimation if a legacy slide animation was started.
// The caller should then draw the animated cursor and return early.
- (void)smearCursorIfNeededWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                                  legacyView:(NSView *)legacyView
                      startedLegacyAnimation:(BOOL *)startedLegacyAnimation {
    if (startedLegacyAnimation) {
        *startedLegacyAnimation = NO;
    }

    // Don't start a new animation while capturing the screenshot for the current one
    if (_cursorSlideAnimator.capturingScreenshot) {
        return;
    }

    // animateMovement is the profile switch for “Animate large movements”. It
    // alone decides whether cursor positions are tracked from frame to frame;
    // everything that can change while the session runs lives in the gate.
    const BOOL smearPreferred = self.animateMovement;
    const BOOL smoothSlideEnabled = self.cursorSmoothSlide;
    const BOOL isLegacyPath = (legacyView != nil);

    // Keep tracking _previousCursorFrame whenever the smear is preferred, even
    // while the gate is closed, so the first animation after it reopens starts
    // from where the cursor actually was on the previous frame.
    if (!smearPreferred && !smoothSlideEnabled) {
        DLog(@"No cursor animation enabled");
        return;
    }
    if (!drawingHelper.cursorIsSolidRectangle) {
        DLog(@"Cursor not a solid rectangle");
        _previousCursorFrame = NSZeroRect;
        return;
    }
    const NSRect cursorFrame = [drawingHelper cursorFrameForSolidRectangle];
    const NSRect documentVisibleRect = [self adjustedDocumentVisibleRectIncludingTopMargin:YES];
    if (_previousCursorFrame.size.width > 0 &&
        cursorFrame.size.width > 0 &&
        !NSEqualRects(cursorFrame, _previousCursorFrame) &&
        NSEqualRects(_previousCursorFrame, NSIntersectionRect(_previousCursorFrame, documentVisibleRect)) &&
        NSEqualRects(cursorFrame, NSIntersectionRect(cursorFrame, documentVisibleRect))) {

        // Convert to visible coordinate space.
        NSRect from = _previousCursorFrame;
        NSRect to = cursorFrame;
        from.origin.y -= documentVisibleRect.origin.y;
        to.origin.y -= documentVisibleRect.origin.y;

        // Check if this should use smooth slide:
        // - cursorSmoothSlide preference is enabled
        // - cursor type supports it (drawingHelper.cursorSupportsSmoothSlide)
        // - 1-cell horizontal move
        // - not a box cursor on the legacy renderer: the legacy animator shows
        //   a cached screenshot with the cursor hidden underneath the sliding
        //   rectangle, so a box cursor's character-inversion would be hidden
        //   entirely for the whole animation. The Metal renderer crossfades
        //   the glyph color by how much of each column the box covers
        //   instead (see applyBoxCursorTextColorTweakForRow: in
        //   iTermMetalPerFrameState.m), so it isn't affected by this
        //   exclusion; a box cursor still just jumps on the legacy renderer.
        const BOOL useSmoothSlide = (smoothSlideEnabled &&
                                     drawingHelper.cursorSupportsSmoothSlide &&
                                     [self shouldSmoothSlideFrom:from to:to] &&
                                     !(isLegacyPath && drawingHelper.cursorType == CURSOR_BOX));
        if (useSmoothSlide) {
            DLog(@"Using smooth slide animation");
            if (isLegacyPath) {
                // Legacy renderer: use direct drawing approach
                [_cursorSlideAnimator beginLegacyAnimationFrom:from
                                                            to:to
                                                         color:drawingHelper.cursorColor
                                                        inView:legacyView];
                if (startedLegacyAnimation) {
                    *startedLegacyAnimation = YES;
                }
            } else {
                // Metal renderer: track animation state, Metal will draw cursor at interpolated position
                [_cursorSlideAnimator beginMetalAnimationFrom:from to:to];
            }
        } else if (smearPreferred && [self smearGateIsOpen]) {
            [self.delegate textViewSmearCursorFrom:from
                                                to:to
                                             color:drawingHelper.cursorColor];
        }
    }
    _previousCursorFrame = cursorFrame;
}

#pragma mark - iTermCursorSlideAnimatorDelegate

- (void)cursorSlideAnimatorNeedsRedrawInRect:(NSRect)rect inView:(NSView *)view {
    [view setNeedsDisplayInRect:rect];
}

- (void)cursorSlideAnimatorSetAnimated:(BOOL)animated {
    _drawingHelper.animated = animated;
}

- (void)cursorSlideAnimatorRequestDelegateRedraw {
    [self requestDelegateRedraw];
}

#pragma mark - Cursor Animation Accessors

- (CGPoint)metalCursorAnimationPixelOffset {
    return [_cursorSlideAnimator cursorPixelOffset];
}

- (BOOL)slideAnimationInProgress {
    return _cursorSlideAnimator.animationInProgress;
}

// Draw in to another view which exactly coincides with the clip view, except it's inset on the top
// and bottom by the margin heights.
- (void)drawRect:(NSRect)rect inView:(NSView *)view {
    if (![_delegate textViewShouldDrawRect]) {
        // Metal code path in use
        [super drawRect:rect];
        return;
    }

    // Fast path for cursor slide animation: if we're animating and this is a redraw
    // of just the animation region, use the cached screenshot + interpolated cursor.
    if ([_cursorSlideAnimator drawAnimatedCursorInRect:rect]) {
        return;
    }

    if (_dataSource.width <= 0) {
        ITCriticalError(_dataSource.width < 0, @"Negative datasource width of %@", @(_dataSource.width));
        return;
    }
    DLog(@"drawing document visible rect %@ for %@", NSStringFromRect(self.textDrawingHelperVisibleRectExcludingTopMargin), self);
    DLog(@"numberOfLines=%@", @(self.dataSource.numberOfLines));

    const CGFloat virtualOffset = [self virtualOffset];

    const NSRect *constRectArray;
    NSInteger rectCount;
    [view getRectsBeingDrawn:&constRectArray count:&rectCount];
    NSMutableData *storage = [NSMutableData dataWithLength:sizeof(NSRect) * rectCount];
    NSRect *rectArray = (NSRect *)[storage mutableBytes];
    for (NSInteger i = 0; i < rectCount; i++) {
        rectArray[i] = constRectArray[i];
        rectArray[i].origin.y += virtualOffset;
        DLog(@"rectArray[%@]=%@", @(i), NSStringFromRect(rectArray[i]));
    }

    __block BOOL startedLegacyAnimation = NO;
    [self performBlockWithFlickerFixerGrid:^{
        // Initialize drawing helper
        [self drawingHelper];
        DLog(@"draw: minY=%@, absLine=%@",
             @(self.textDrawingHelperVisibleRectExcludingTopMargin.origin.y),
             @([_drawingHelper coordRangeForRect:self.textDrawingHelperVisibleRectExcludingTopMargin].start.y + _dataSource.totalScrollbackOverflow));

        if (_drawingHook) {
            // This is used by tests to customize the draw helper.
            _drawingHook(_drawingHelper);
        }

        // This must come BEFORE drawing so that the animator's animationInProgress is set
        // before cursor visibility is determined.
        // Pass the legacy view so the legacy animation approach is used instead of overlay.
        [self smearCursorIfNeededWithDrawingHelper:_drawingHelper
                                        legacyView:view
                            startedLegacyAnimation:&startedLegacyAnimation];

        NSRect virtualRect = rect;
        virtualRect.origin.y += virtualOffset;

        if (gDebugLogging) {
            DLog(@"DRAW vrect=%@ voff=%@ time=%@ session=%@", NSStringFromRect(virtualRect), @(virtualOffset), @([NSDate timeIntervalSinceReferenceDate]), self.delegate);
        }


        [NSGraphicsContext saveGraphicsState];
        [_drawingHelper drawTextViewContentInRect:virtualRect rectsPtr:rectArray rectCount:rectCount virtualOffset:virtualOffset];

        [NSGraphicsContext restoreGraphicsState];

        // Optional debug overlay: highlight each visible prompt mark's command
        // range (green) and excluded subranges (red). Gated by an advanced
        // setting and runs only on the legacy renderer (this method is only
        // reached when textViewShouldDrawRect returns YES).
        if ([iTermAdvancedSettingsModel debugShowPromptMarkRangesInLegacyRenderer]) {
            [NSGraphicsContext saveGraphicsState];
            [self drawDebugPromptMarkOverlayInRect:virtualRect virtualOffset:virtualOffset];
            [NSGraphicsContext restoreGraphicsState];
        }

        const NSRect indicatorsRect = NSRectSubtractingVirtualOffset(_drawingHelper.indicatorFrame, MAX(0, virtualOffset));

        if (!_drawingHelper.offscreenCommandLine) {
            // Draw indicators under timestamps since they take precedence.
            [_indicatorsHelper drawInFrame:indicatorsRect];
        }
        [_drawingHelper drawTimestampsWithVirtualOffset:virtualOffset];
        [_drawingHelper drawOffscreenCommandLineWithVirtualOffset:virtualOffset];
        if (_drawingHelper.offscreenCommandLine) {
            // Draw indicators over offscreen command line so it isn't completely obscured.
            [_indicatorsHelper drawInFrame:indicatorsRect];
        }

        // Not sure why this is needed, but for some reason this view draws over its subviews.
        // Don't do this during screenshot capture for animation - it causes unnecessary redraws.
        if (!_cursorSlideAnimator.capturingScreenshot) {
            for (NSView *subview in [self subviews]) {
                [subview setNeedsDisplay:YES];
            }
        }

        if (_drawingHelper.blinkingFound && _blinkAllowed) {
            // The user might have used the scroll wheel to cause blinking text to become
            // visible. Make sure the timer is running if anything onscreen is
            // blinking.
            [self.delegate textViewWillNeedUpdateForBlink];
        }

        // Handle cursor drawing during animation.
        // The normal draw above didn't draw the cursor because animationInProgress was YES.
        // Don't draw cursor during screenshot capture - we want the screenshot to be cursor-free.
        [_cursorSlideAnimator drawCursorAfterNormalDrawInView:view
                                             startedThisFrame:startedLegacyAnimation];
    }];
    [self shiftTrackingChildWindows];

    if (_drawingHelper.cursorBlinkFadeWantsRedraw) {
        // Keep the smooth-blink cycle going by scheduling another cursor redraw.
        // This is a self-sustaining loop that runs at the display refresh rate
        // (like the cursor slide animator) rather than relying on the session's
        // update cadence, which can be slow when idle. The delay is 0 mid-fade
        // and the remaining dwell time while holding at an extreme, so we don't
        // burn frames while the cursor is just sitting fully on or fully off.
        const NSTimeInterval delay = MAX(0, _drawingHelper.cursorBlinkFadeTimeUntilNextFrame);
        __weak __typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf setCursorNeedsDisplay];
        });
    }
}

#pragma mark - Debug overlay for prompt-mark ranges

// Walks every visible line, finds the unique prompt marks intersecting the
// viewport, and outlines each one's promptRange (blue), commandRange (green),
// and excludedSubranges (red). Cell coordinates are converted to view coords
// via the same rectForCoordRange helper the rest of the legacy draw path uses,
// so the outlines line up with cells exactly.
- (void)drawDebugPromptMarkOverlayInRect:(NSRect)rect virtualOffset:(CGFloat)virtualOffset {
    const VT100GridCoordRange visible = [_drawingHelper coordRangeForRect:rect];
    if (visible.start.y > visible.end.y) {
        return;
    }
    const long long overflow = _dataSource.totalScrollbackOverflow;
    NSMutableSet<NSString *> *drawnGuids = [NSMutableSet set];

    for (int line = visible.start.y; line <= visible.end.y; line++) {
        id<VT100ScreenMarkReading> mark = [_dataSource screenMarkOnLine:line];
        if (!mark || !mark.isPrompt) {
            continue;
        }
        NSString *guid = mark.guid;
        if (guid && [drawnGuids containsObject:guid]) {
            continue;
        }
        if (guid) {
            [drawnGuids addObject:guid];
        }

        // Blue outline around the prompt range (start of A to start of B).
        // Drawn first so adjacent green/red outlines paint over it on the cell
        // boundary if any are coincident.
        const VT100GridAbsCoordRange prompt = mark.promptRange;
        if (prompt.start.y >= 0 && prompt.end.y >= 0 && prompt.start.x >= 0 &&
            !VT100GridAbsCoordEquals(prompt.start, prompt.end)) {
            [self drawDebugRectsForAbsCoordRange:prompt
                                            color:[NSColor systemBlueColor]
                                         overflow:overflow
                                    virtualOffset:virtualOffset];
        }

        // Green outline around the typed command range (start of B to start of C).
        const VT100GridAbsCoordRange cmd = mark.commandRange;
        if (cmd.start.y >= 0 && cmd.end.y >= 0 && cmd.start.x >= 0) {
            [self drawDebugRectsForAbsCoordRange:cmd
                                            color:[NSColor systemGreenColor]
                                         overflow:overflow
                                    virtualOffset:virtualOffset];
        }

        // Red outline around each excluded subrange (PS2 prefixes, right-prompt).
        for (iTermResilientCoordinateRange *rcRange in mark.excludedSubranges) {
            if (rcRange.start.status != StatusValid ||
                rcRange.end.status != StatusValid) {
                continue;
            }
            [self drawDebugRectsForAbsCoordRange:rcRange.absRange
                                            color:[NSColor systemRedColor]
                                         overflow:overflow
                                    virtualOffset:virtualOffset];
        }
    }
}

// Draws a one-pixel outline around the cells covered by `absRange`. For a
// multi-row range, draws one outlined rect per row (first row from start.x to
// end of line, last row from 0 to end.x, intermediate rows full-width).
- (void)drawDebugRectsForAbsCoordRange:(VT100GridAbsCoordRange)absRange
                                 color:(NSColor *)color
                              overflow:(long long)overflow
                         virtualOffset:(CGFloat)virtualOffset {
    const VT100GridCoordRange range = VT100GridCoordRangeFromAbsCoordRange(absRange, overflow);
    if (range.start.y < 0 || range.end.y < 0 || range.start.y > range.end.y) {
        return;
    }
    const NSSize cellSize = _drawingHelper.cellSize;
    const CGFloat margin = [iTermPreferences sideMargins];
    const int width = _dataSource.width;
    // NSFrameRect (the primitive iTermFrameRect calls) uses the current fill
    // color and a default operation of NSCompositingOperationCopy — `setStroke`
    // would have no effect and the rect would draw black. Use `-set` so both
    // fill and stroke are configured, and explicitly use the sourceOver
    // operation so the outline composites onto the text underneath instead
    // of stamping a hard-edged colored box over it.
    [color set];

    for (int y = range.start.y; y <= range.end.y; y++) {
        const int x0 = (y == range.start.y) ? range.start.x : 0;
        const int x1 = (y == range.end.y) ? range.end.x : width;
        if (x1 <= x0) {
            continue;
        }
        const NSRect r = NSMakeRect(margin + x0 * cellSize.width,
                                    y * cellSize.height,
                                    (x1 - x0) * cellSize.width,
                                    cellSize.height);
        // Inset by 1 so the 2-pixel border sits inside the cell bounds and
        // doesn't clip against the next row's outline.
        const NSRect inset = NSInsetRect(r, 1.0, 1.0);
        iTermFrameRectWithWidthUsingOperation(inset, 2.0,
                                              NSCompositingOperationSourceOver,
                                              virtualOffset);
    }
}

// This view is visible only when annotations are revealed. They are subviews, and while macOS does
// sometimes decide to draw subviews of alpha=0 views, it doesn't always! So we make ourselves
// alpha=1 but clear when an annotation is visible.
- (void)drawRect:(NSRect)rect {
    DLog(@"-[PTYTextView drawRect:]");
    rect = NSIntersectionRect(rect, self.bounds);
    [[NSColor clearColor] set];
    NSRectFillUsingOperation(rect, NSCompositingOperationCopy);
}

// Note that this isn't actually the visible rect because it starts below the top margin.
- (NSRect)textDrawingHelperVisibleRectExcludingTopMargin {
    return [self adjustedDocumentVisibleRectIncludingTopMargin:NO];
}

- (NSRect)textDrawingHelperVisibleRectIncludingTopMargin {
    return [self adjustedDocumentVisibleRectIncludingTopMargin:YES];
}

- (NSRect)bottommostRectExcludingTopMargin:(BOOL)excludeTopMargin {
    const int height = _dataSource.height;
    return [self visibleRectExcludingTopMargin:excludeTopMargin
                                 startingAtRow:_dataSource.numberOfLines - height + _drawingHelper.numberOfIMELines];
}

- (NSRect)visibleRectExcludingTopMargin:(BOOL)excludeTopMargin
                          startingAtRow:(int)row {
    // This is necessary because of the special case in -drawRect:inView:
    NSRect rect = self.enclosingScrollView.documentVisibleRect;
    // Subtract the top margin's height.
    rect.origin.y = row * _lineHeight;
    if (excludeTopMargin) {
        rect.size.height -= [iTermPreferences topBottomMargins];
    } else {
        rect.origin.y -= [iTermPreferences topBottomMargins];
    }
    return rect;
}

- (void)performBlockWithFlickerFixerGrid:(void (NS_NOESCAPE ^)(void))block {
    __block PTYTextViewSynchronousUpdateState *originalState = nil;
    [_dataSource performBlockWithSavedGrid:^(id<PTYTextViewSynchronousUpdateStateReading>  _Nullable savedState) {
        if (savedState) {
            originalState = [self syncUpdateState];
            DLog(@"PTYTextView.performBlockWithFlickerFixerGrid: set cusrorVisible=%@", _cursorVisible ? @"true": @"false");
            [self loadSyncUpdateState:savedState];
        } else {
            DLog(@"PTYTextView.performBlockWithFlickerFixerGrid: (no saved grid) cusrorVisible=%@", _cursorVisible ? @"true": @"false");
        }

        _terminalButtonsCacheDepth += 1;
        block();
        _terminalButtonsCacheDepth -= 1;
        if (_terminalButtonsCacheDepth == 0) {
            [_cachedTerminalButtons release];
            _cachedTerminalButtons = nil;
        }
    }];
    if (originalState) {
        [self loadSyncUpdateState:originalState];
    }
}

- (void)loadSyncUpdateState:(id<PTYTextViewSynchronousUpdateStateReading>)savedState {
    _cursorVisible = savedState.cursorVisible;
    _drawingHelper.colorMap = savedState.colorMap;
    [_colorMap autorelease];
    _colorMap = [savedState.colorMap retain];
}

- (PTYTextViewSynchronousUpdateState *)syncUpdateState {
    PTYTextViewSynchronousUpdateState *originalState = [[[PTYTextViewSynchronousUpdateState alloc] init] autorelease];
    originalState.colorMap = _colorMap;
    originalState.cursorVisible = _cursorVisible;
    return originalState;
}


- (void)setSuppressDrawing:(BOOL)suppressDrawing {
    if (suppressDrawing == _suppressDrawing) {
        return;
    }
    DLog(@"Set suppressDrawing to %@ from %@", @(suppressDrawing), [NSThread callStackSymbols]);
    _suppressDrawing = suppressDrawing;
    // Using a layer in a view inside a scrollview is a disaster, per macOS
    // tradition (insane drawing artifacts, especially when scrolling). But
    // not using a layer makes it godawful slow (rdar://45295749).
    // So use a layer when the view is hidden, and remove it when visible.
    if (suppressDrawing) {
        self.layer = [[[CALayer alloc] init] autorelease];
    } else {
        self.layer = nil;
    }
    PTYScrollView *scrollView = (PTYScrollView *)self.enclosingScrollView;
    [scrollView.verticalScroller setNeedsDisplay:YES];
}

- (BOOL)drawingHelperIsValid {
    return _drawingHelper.delegate != nil;
}

// Configures a drawing helper with all necessary properties.
// If forOffscreen is YES, interactive features (cursor, selection, etc.) are disabled.
// This is the single source of truth for drawing helper configuration.
- (void)configureDrawingHelper:(iTermTextDrawingHelper *)helper forOffscreen:(BOOL)forOffscreen {
    // Rendering settings that apply to both onscreen and offscreen
    helper.cellSize = NSMakeSize(_charWidth, _lineHeight);
    helper.cellSizeWithoutSpacing = NSMakeSize(_charWidthWithoutSpacing, _charHeightWithoutSpacing);
    helper.ambiguousIsDoubleWidth = [_delegate textViewAmbiguousWidthCharsAreDoubleWidth];
    helper.normalization = [_delegate textViewUnicodeNormalizationForm];
    helper.hasBackgroundImage = [_delegate textViewHasBackgroundImage];
    helper.gridSize = VT100GridSizeMake(_dataSource.width, _dataSource.height);
    helper.numberOfLines = _dataSource.numberOfLines;
    helper.totalScrollbackOverflow = [_dataSource totalScrollbackOverflow];
    helper.numberOfScrollbackLines = [_dataSource numberOfScrollbackLines];
    helper.reverseVideo = _dataSource.terminalReverseVideo;
    helper.transparencyAlpha = [self transparencyAlpha];
    helper.now = [NSDate timeIntervalSinceReferenceDate];
    helper.thinStrokes = _thinStrokes;
    helper.baselineOffset = [self minimumBaselineOffset];
    helper.underlineOffset = [self minimumUnderlineOffset];
    helper.boldAllowed = _useBoldFont;
    helper.italicAllowed = _useItalicFont;
    helper.fontProvider = _fontTable.fontProvider;
    helper.unicodeVersion = [_delegate textViewUnicodeVersion];
    helper.asciiLigatures = _fontTable.anyASCIIDefaultLigatures || _asciiLigatures;
    helper.nonAsciiLigatures = _fontTable.anyNonASCIIDefaultLigatures || _nonAsciiLigatures;
    helper.useNativePowerlineGlyphs = self.useNativePowerlineGlyphs;
    helper.forceAntialiasingOnRetina = [iTermAdvancedSettingsModel forceAntialiasingOnRetina];
    helper.blend = MIN(MAX(0.05, [_delegate textViewBlend]), 1);
    helper.colorMap = _colorMap;
    helper.fontTable = self.fontTable;
    [helper setKittyImageDraws:[self.dataSource kittyImageDraws]
placeholderLinesOfHiddenScreen:[self.dataSource kittyPlaceholderLinesOfHiddenScreen]];
    helper.marginColor = _marginColor;
    helper.extraMargins = forOffscreen ? NSEdgeInsetsZero : self.delegate.textViewExtraMargins;

    // Properties set by setters that affect rendering
    BOOL isRetina = self.window.backingScaleFactor > 1;
    helper.isRetina = isRetina;
    helper.antiAliasedShift = isRetina ? 0.5 : 0;
    helper.useNonAsciiFont = _useNonAsciiFont;
    helper.useCustomBoldColor = _useCustomBoldColor;
    // These properties are only stored in _drawingHelper (no backing ivars), so copy from there
    helper.asciiAntiAlias = _drawingHelper.asciiAntiAlias;
    helper.nonAsciiAntiAlias = _drawingHelper.nonAsciiAntiAlias;
    helper.minimumContrast = _drawingHelper.minimumContrast;
    helper.transparencyAffectsOnlyDefaultBackgroundColor = _drawingHelper.transparencyAffectsOnlyDefaultBackgroundColor;
    helper.useSmartCursorColor = _drawingHelper.useSmartCursorColor;
    helper.hdrCursorEnabled = _drawingHelper.hdrCursorEnabled;
    helper.hdrCursorBrightness = _drawingHelper.hdrCursorBrightness;
    helper.hdrTextEnabled = _drawingHelper.hdrTextEnabled;
    helper.hdrTextBrightness = _drawingHelper.hdrTextBrightness;

    if (forOffscreen) {
        // Offscreen rendering: disable all interactive features
        helper.showStripes = NO;
        helper.cursorBlinking = NO;
        helper.excess = 0;
        helper.selection = nil;
        helper.cursorGuideColor = nil;
        helper.cursorCoord = VT100GridCoordMake(-1, -1);
        helper.textViewIsActiveSession = NO;
        helper.textViewIsFirstResponder = NO;
        helper.isInKeyWindow = NO;
        helper.shouldDrawFilledInCursor = NO;
        helper.isFrontTextView = NO;
        helper.drawMarkIndicators = NO;
        helper.useThemeMarkColors = [_delegate textViewShouldUseThemeMarkColors];
        helper.showSearchingCursor = NO;
        helper.copyMode = NO;
        helper.copyModeSelecting = NO;
        helper.copyModeCursorCoord = VT100GridCoordMake(-1, -1);
        helper.passwordInput = NO;
        helper.badgeTopMargin = 0;
        helper.badgeRightMargin = 0;
        helper.shouldShowTimestamps = NO;
        helper.softAlternateScreenMode = NO;
        helper.useSelectedTextColor = NO;
        helper.isCursorVisible = NO;
        helper.linesToSuppress = VT100GridRangeMake(-1, 0);
        helper.pointsOnBottomToSuppressDrawing = 0;
        helper.forceRegularBottomMargin = NO;
        helper.selectedCommandRegion = NSMakeRange(NSNotFound, 0);
        helper.folds = nil;
        helper.rightExtra = 0;
        helper.panelReservation = 0;
        helper.highlightedBlockLineRange = NSMakeRange(NSNotFound, 0);
        helper.timestampBaseline = 0;
        helper.offscreenCommandLine = nil;
        helper.showDropTargets = NO;
        helper.dropLine = -1;
        helper.highlightCursorLine = NO;
        helper.blinkAllowed = NO;
        helper.blinkingItemsVisible = YES;
    } else {
        // Onscreen rendering: use actual values
        helper.showStripes = (_showStripesWhenBroadcastingInput &&
                              [_delegate textViewSessionIsBroadcastingInput:YES]);
        helper.cursorBlinking = [self isCursorBlinking];
        helper.excess = [self excess];
        helper.selection = _selection;
        helper.cursorGuideColor = [_delegate textViewCursorGuideColor];
        helper.cursorCoord = VT100GridCoordMake(_dataSource.cursorX - 1,
                                                _dataSource.cursorY - 1);
        helper.textViewIsActiveSession = [self.delegate textViewIsActiveSession];
        helper.textViewIsFirstResponder = self.window.firstResponder == self;
        helper.isInKeyWindow = [self isInKeyWindow];
        helper.shouldDrawFilledInCursor = [self.delegate textViewShouldDrawFilledInCursor];
        helper.isFrontTextView = (self == [[iTermController sharedInstance] frontTextView]);
        helper.drawMarkIndicators = [_delegate textViewShouldShowMarkIndicators];
        helper.useThemeMarkColors = [_delegate textViewShouldUseThemeMarkColors];
        helper.showSearchingCursor = _showSearchingCursor;
        helper.copyMode = _delegate.textViewCopyMode;
        helper.copyModeSelecting = _delegate.textViewCopyModeSelecting;
        helper.copyModeCursorCoord = _delegate.textViewCopyModeCursorCoord;
        helper.passwordInput = ([self isInKeyWindow] &&
                                [_delegate textViewIsActiveSession] &&
                                _delegate.textViewPasswordInput);
        helper.badgeTopMargin = [_delegate textViewBadgeTopMargin];
        helper.badgeRightMargin = [_delegate textViewBadgeRightMargin];
        helper.shouldShowTimestamps = self.showTimestamps;
        helper.softAlternateScreenMode = self.dataSource.terminalSoftAlternateScreenMode;
        helper.useSelectedTextColor = self.delegate.textViewShouldUseSelectedTextColor;
        const BOOL autoComposerOpen = [self.delegate textViewIsAutoComposerOpen];
        helper.isCursorVisible = _cursorVisible && !autoComposerOpen;
        helper.linesToSuppress = self.delegate.textViewLinesToSuppressDrawing;
        helper.pointsOnBottomToSuppressDrawing = self.delegate.textViewPointsOnBottomToSuppressDrawing;
        helper.forceRegularBottomMargin = autoComposerOpen;
        helper.selectedCommandRegion = [self relativeRangeFromAbsLineRange:self.findOnPageHelper.absLineRange];
        const VT100GridRange range = [self rangeOfVisibleLines];
        helper.folds = [self.dataSource foldsInRange:range];
        helper.rightExtra = self.delegate.textViewRightExtra;
        helper.panelReservation = self.delegate.textViewPanelReservation;
        helper.highlightedBlockLineRange = _hoverBlockFoldButton ? [self relativeRangeFromAbsLineRange:_hoverBlockFoldButton.absLineRange] : NSMakeRange(NSNotFound, 0);
        helper.timestampBaseline = _timestampBaseline;
    }
}

- (iTermTextDrawingHelper *)drawingHelper {
    [self configureDrawingHelper:_drawingHelper forOffscreen:NO];

    DLog(@"PTYTextView: setting kittyImageDraws on drawingHelper, count=%lu", (unsigned long)_drawingHelper.kittyImageDraws.count);
    if (gDebugLogging) {
        for (NSUInteger i = 0; i < _drawingHelper.kittyImageDraws.count; i++) {
            iTermKittyImageDraw *draw = _drawingHelper.kittyImageDraws[i];
            DLog(@"  draw[%lu]: imageID=%u (0x%x) placementID=%u virtual=%@ placementSize=%dx%d",
                 (unsigned long)i, draw.imageID, draw.imageID, draw.placementID,
                 draw.virtual ? @"YES" : @"NO",
                 draw.placementSize.width, draw.placementSize.height);
        }
    }

    [_drawingHelper updateCachedMetrics];
    [self updateTooltipsForButtons:[_drawingHelper updateButtonFrames]];

    const VT100GridRange range = [self rangeOfVisibleLines];
    const int topBottomMargin = [iTermPreferences topBottomMargins];
    if ([_delegate textViewShouldShowOffscreenCommandLineAt:range.location] &&
        self.enclosingScrollView.contentView.bounds.origin.y > topBottomMargin) {
        _drawingHelper.offscreenCommandLine = [self.dataSource offscreenCommandLineBefore:range.location];
    } else {
        _drawingHelper.offscreenCommandLine = nil;
    }

    CGFloat rightMargin = 0;
    if (self.showTimestamps) {
        [_drawingHelper createTimestampDrawingHelperWithFontInfo:_fontTable.asciiFont];
        rightMargin = _drawingHelper.timestampDrawHelper.maximumWidth + 8;
    }
    // Indicators must also clear the right-gutter panels, which sit outboard
    // of where timestamps draw.
    rightMargin += self.delegate.textViewPanelReservation;
    _drawingHelper.indicatorFrame = [self configureIndicatorsHelperWithRightMargin:rightMargin];
    [_drawingHelper didFinishSetup];

    return _drawingHelper;
}

// Creates a new drawing helper configured for offscreen rendering.
// This helper is independent of _drawingHelper and can be used without affecting screen rendering.
- (iTermTextDrawingHelper *)newDrawingHelperForOffscreenRendering {
    iTermTextDrawingHelper *helper = [[iTermTextDrawingHelper alloc] init];
    helper.delegate = (id<iTermTextDrawingHelperDelegate>)self;
    [self configureDrawingHelper:helper forOffscreen:YES];
    // didFinishSetup is deferred to configureForOffscreenRenderingWithFrame:visibleRect:,
    // which the caller invokes next. That method computes _asciiLigaturesAvailable
    // before finishing setup, so ligature state is propagated correctly. Calling
    // didFinishSetup here would snapshot a stale (NO) value into the builder.
    return helper;
}

- (void)updateTooltipsForButtons:(NSArray<iTermTerminalButton *> *)buttons {
    if (!buttons.count && _haveTooltips) {
        [self removeAllToolTips];
        _haveTooltips = NO;
        return;
    }
    if ([buttons anyWithBlock:^BOOL(iTermTerminalButton *button) {
        return !NSEqualRects(button.lastTooltipRect, button.desiredFrame);
    }]) {
        DLog(@"Update tooltips");
        [self removeAllToolTips];
        [buttons enumerateObjectsUsingBlock:^(iTermTerminalButton *button, NSUInteger idx, BOOL *stop) {
            [self addToolTipRect:button.desiredFrame owner:button userData:NULL];
            button.lastTooltipRect = button.desiredFrame;
        }];
        _haveTooltips = YES;
    }
}

- (NSRange)relativeRangeFromAbsLineRange:(NSRange)absRange {
    long long first = absRange.location;
    long long last = NSMaxRange(absRange);
    long long offset = _dataSource.totalScrollbackOverflow;
    first -= offset;
    last -= offset;
    first = MAX(0, first);
    last = MAX(first, last);
    return NSMakeRange(first, last - first);
}

- (NSPoint)currentMouseCursorCoordinate:(out BOOL *)validPtr {
    NSEvent *currentEvent = [NSApp currentEvent];
    if (!currentEvent || !self.window) {
        *validPtr = NO;
        return NSZeroPoint;
    }
    NSPoint mouseLocationInWindow = [currentEvent locationInWindow];
    NSPoint mouseLocationInScreen = [[self window] convertPointToScreen:mouseLocationInWindow];

    NSRect viewFrameInWindow = [self frame];
    NSRect viewFrameInScreen = [[self window] convertRectToScreen:viewFrameInWindow];

    *validPtr = NSPointInRect(mouseLocationInScreen, viewFrameInScreen);
    return mouseLocationInWindow;
}

- (NSColor *)defaultBackgroundColor {
    CGFloat alpha = [self useTransparency] ? 1 - _transparency : 1;
    return [[_colorMap processedBackgroundColorForBackgroundColor:[_colorMap colorForKey:kColorMapBackground]] colorWithAlphaComponent:alpha];
}

- (NSColor *)defaultTextColor {
    return [_colorMap processedTextColorForTextColor:[_colorMap colorForKey:kColorMapForeground]
                                 overBackgroundColor:[self defaultBackgroundColor]
                              disableMinimumContrast:NO];
}

- (void)updateMarkedTextAttributes {
    // During initialization, this may be called before the non-ascii font is set so we use a system
    // font as a placeholder.
    NSDictionary *theAttributes =
        @{ NSBackgroundColorAttributeName: [self defaultBackgroundColor] ?: [NSColor blackColor],
           NSForegroundColorAttributeName: [self defaultTextColor] ?: [NSColor whiteColor],
           NSFontAttributeName: _fontTable.defaultNonASCIIFont.font ?: [NSFont systemFontOfSize:12],
           NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle | NSUnderlineByWord) };

    [self setMarkedTextAttributes:theAttributes];
}

- (void)updateScrollerForBackgroundColor {
    PTYScroller *scroller = [_delegate textViewVerticalScroller];
    NSColor *backgroundColor = [_colorMap colorForKey:kColorMapBackground];
    const BOOL isDark = [backgroundColor isDark];

    if (isDark) {
        // Dark background, any theme, any OS version
        scroller.knobStyle = NSScrollerKnobStyleLight;
    } else {
        if (self.effectiveAppearance.it_isDark) {
            // Light background, dark theme — issue 8322
            scroller.knobStyle = NSScrollerKnobStyleDark;
        } else {
            // Light background, light theme
            scroller.knobStyle = NSScrollerKnobStyleDefault;
        }
    }

    // The knob style is used only for overlay scrollers. In the minimal theme, the window decorations'
    // colors are based on the terminal background color. That means the appearance must be changed to get
    // legacy scrollbars to change color.
    if ([self.delegate textViewTerminalBackgroundColorDeterminesWindowDecorationColor]) {
        DLog(@"%@ set scroller appearance using isDark=%@", self, @(isDark));
        scroller.appearance = isDark ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    } else {
        DLog(@"%@ set scroller appearance to nil", self);
        scroller.appearance = nil;
    }
}

// Number of extra lines below the last line of text that are always the background color.
// This is 2 except for just after the frame has changed and things are resizing.
- (double)excess {
    NSRect visibleRectExcludingTopAndBottomMargins = [self scrollViewContentSize];
    visibleRectExcludingTopAndBottomMargins.size.height -= [iTermPreferences topBottomMargins] * 2;  // Height without top and bottom margins.
    int rows = visibleRectExcludingTopAndBottomMargins.size.height / _lineHeight;
    double heightOfTextRows = rows * _lineHeight;
    const CGFloat bottomMarginHeight = [iTermPreferences topBottomMargins];
    const CGFloat visibleHeightExceptTopMargin = NSHeight(visibleRectExcludingTopAndBottomMargins) + bottomMarginHeight;
    return MAX(visibleHeightExceptTopMargin - heightOfTextRows,
               bottomMarginHeight);  // Never have less than VMARGIN excess, but it can be more (if another tab has a bigger font)
}

- (BOOL)getAndResetDrawingAnimatedImageFlag {
    // Also return YES if cursor slide animation is in progress, to ensure
    // Metal keeps rendering at high cadence during the animation
    BOOL animatorInProgress = _cursorSlideAnimator.animationInProgress;
    BOOL result = _drawingHelper.animated || animatorInProgress;
    _drawingHelper.animated = NO;
    return result;
}

- (void)noteAnimationIsRunning {
    _drawingHelper.animated = YES;
}

- (BOOL)hasUnderline {
    return _drawingHelper.underlinedRange.coordRange.start.x >= 0;
}

// Reset underlined chars indicating cmd-clickable url.
- (BOOL)removeUnderline {
    if (![self hasUnderline]) {
        return NO;
    }
    _drawingHelper.underlinedRange =
        VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(-1, -1, -1, -1), 0, 0);
    [self requestDelegateRedraw];  // It would be better to just display the underlined/formerly underlined area.
    return YES;
}

#pragma mark - Indicators

- (NSRect)configureIndicatorsHelperWithRightMargin:(CGFloat)rightMargin {
    NSColor *backgroundColor = [_colorMap colorForKey:kColorMapBackground];
    const BOOL isDark = [backgroundColor isDark];

    [_indicatorsHelper setIndicator:kiTermIndicatorMaximized
                            visible:[_delegate textViewIsMaximized]
                     darkBackground:isDark];
    const NSInteger hiddenFloatingPanes = ([_delegate respondsToSelector:@selector(textViewNumberOfHiddenFloatingPanes)] ?
                                           [_delegate textViewNumberOfHiddenFloatingPanes] : 0);
    _indicatorsHelper.hiddenFloatingPaneCount = hiddenFloatingPanes;
    if (hiddenFloatingPanes > 0 && [_delegate respondsToSelector:@selector(textViewHiddenFloatingPanesBadge)]) {
        _indicatorsHelper.hiddenFloatingPanesBadge = [_delegate textViewHiddenFloatingPanesBadge];
    } else {
        _indicatorsHelper.hiddenFloatingPanesBadge = nil;
    }
    [_indicatorsHelper setIndicator:kiTermIndicatorHiddenFloatingPanes
                            visible:hiddenFloatingPanes > 0
                     darkBackground:isDark];
    const BOOL receivesBroadcasts = [_delegate textViewSessionIsBroadcastingInput:YES];
    const BOOL sendsBroadcasts = [_delegate textViewSessionIsBroadcastingInput:NO];
    [_indicatorsHelper setIndicator:kItermIndicatorBroadcastInput
                            visible:sendsBroadcasts
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kItermIndicatorBroadcastInputReceiver
                            visible:receivesBroadcasts && !sendsBroadcasts
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorCoprocess
                            visible:[_delegate textViewHasCoprocess]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorAlert
                            visible:[_delegate alertOnNextMark]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorAllOutputSuppressed
                            visible:[_delegate textViewSuppressingAllOutput]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorZoomedIn
                            visible:[_delegate textViewIsZoomedIn]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorCopyMode
                            visible:[_delegate textViewCopyMode]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorDebugLogging
                            visible:gDebugLogging
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorFilter
                            visible:[_delegate textViewIsFiltered]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorPinned
                            visible:[_delegate textViewInPinnedHotkeyWindow]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorAIChatLinked
                            visible:[_delegate textViewSessionIsLinkedToAIChat]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorAIChatStreaming
                            visible:[_delegate textViewSessionIsStreamingToAIChat]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorChannel
                            visible:[_delegate textViewSessionHasChannelParent]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorBufferingInput
                            visible:[_delegate textViewIsBufferingInput]
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorShowRememberedAlerts
                            visible:gShowRememberedAlerts
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorScreenshotMode
                            visible:[_delegate textViewIsInScreenshotMode]
                     darkBackground:isDark];
    const BOOL secureByUser = [[iTermSecureKeyboardEntryController sharedInstance] enabledByUserDefault];
    const BOOL secure = [[iTermSecureKeyboardEntryController sharedInstance] isEnabled];
    const BOOL allowSecureKeyboardEntryIndicator = [iTermAdvancedSettingsModel showSecureKeyboardEntryIndicator];
    [_indicatorsHelper setIndicator:kiTermIndicatorSecureKeyboardEntry_User
                            visible:secure && secureByUser && allowSecureKeyboardEntryIndicator
                     darkBackground:isDark];
    [_indicatorsHelper setIndicator:kiTermIndicatorSecureKeyboardEntry_Forced
                            visible:secure && !secureByUser && allowSecureKeyboardEntryIndicator
                     darkBackground:isDark];
    [_indicatorsHelper configurationDidComplete];
    NSRect rect = self.visibleRect;
    // Anchor the top-right indicators to the content's right edge (bounds) rather than the visible
    // right edge. Normally these coincide, but while swiping between tabs the text view is
    // horizontally clipped by the tab view, so visibleRect shifts every frame. Because the indicators
    // are composited translucently and the live session keeps redrawing during the swipe, anchoring
    // to the shifting visible edge draws them at a different content x each frame and leaves a
    // horizontal smear. Anchoring to bounds keeps them glued to the content so they slide cleanly.
    rect.size.width = NSMaxX(self.bounds) - NSMinX(rect) - rightMargin;
    return rect;
}

- (void)useBackgroundIndicatorChanged:(NSNotification *)notification {
    _showStripesWhenBroadcastingInput = [iTermApplication.sharedApplication delegate].useBackgroundPatternIndicator;
    [self requestDelegateRedraw];
}

#pragma mark - Geometry

- (NSRect)offscreenCommandLineFrameForView:(NSView *)view {
    NSRect base = [iTermTextDrawingHelper offscreenCommandLineFrameForVisibleRect:self.enclosingScrollView.documentVisibleRect
                                                                         cellSize:NSMakeSize(self.charWidth, self.lineHeight)
                                                                         gridSize:VT100GridSizeMake(self.dataSource.width,
                                                                                                    self.dataSource.height)];
    return [self convertRect:base toView:view];
}

- (NSRect)scrollViewContentSize {
    NSRect r = NSMakeRect(0, 0, 0, 0);
    r.size = [[self enclosingScrollView] contentSize];
    return r;
}

- (CGFloat)desiredHeight {
    // Force the height to always be correct
    return ([_dataSource numberOfLines] * _lineHeight +
            [self excess] +
            _drawingHelper.numberOfIMELines * _lineHeight);
}

- (NSPoint)locationInTextViewFromEvent:(NSEvent *)event {
    NSPoint locationInWindow = [event locationInWindow];
    NSPoint locationInTextView = [self convertPoint:locationInWindow fromView:nil];
    locationInTextView.x = ceil(locationInTextView.x);
    locationInTextView.y = ceil(locationInTextView.y);
    // Clamp the y position to be within the view. Sometimes we get events we probably shouldn't.
    locationInTextView.y = MIN(self.frame.size.height - 1,
                               MAX(0, locationInTextView.y));
    return locationInTextView;
}

- (BOOL)coordinateIsInMutableArea:(VT100GridCoord)coord {
    return coord.y >= self.dataSource.numberOfScrollbackLines;
}

- (NSRect)visibleContentRect {
    NSRect visibleRect = [[self enclosingScrollView] documentVisibleRect];
    visibleRect.size.height -= [self excess];
    visibleRect.size.height -= [iTermPreferences topBottomMargins];
    return visibleRect;
}

- (VT100GridRange)rangeOfVisibleLines {
    NSRect visibleRect = [self visibleContentRect];
    int start = [self coordForPoint:visibleRect.origin allowRightMarginOverflow:NO].y;
    int end = [self coordForPoint:NSMakePoint(0, NSMaxY(visibleRect) - 1) allowRightMarginOverflow:NO].y;
    return VT100GridRangeMake(start, MAX(0, end - start + 1));
}

- (long long)firstVisibleAbsoluteLineNumber {
    NSRect visibleRect = [[self enclosingScrollView] documentVisibleRect];
    long long firstVisibleLine = visibleRect.origin.y / _lineHeight;
    return firstVisibleLine + _dataSource.totalScrollbackOverflow;
}

- (NSRect)gridRect {
    NSRect visibleRect = [self visibleRect];
    int lineStart = [_dataSource numberOfLines] - [_dataSource height];
    int lineEnd = [_dataSource numberOfLines];
    return NSMakeRect(visibleRect.origin.x,
                      lineStart * _lineHeight,
                      visibleRect.origin.x + visibleRect.size.width,
                      (lineEnd - lineStart + 1) * _lineHeight);
}

- (NSRect)rectWithHalo:(NSRect)rect {
    const int kHaloWidth = 4;
    rect.origin.x = rect.origin.x - _charWidth * kHaloWidth;
    rect.origin.y -= _lineHeight;
    rect.size.width = self.frame.size.width + _charWidth * 2 * kHaloWidth;
    rect.size.height += _lineHeight * 2;

    return rect;
}

#pragma mark - Accessors

- (void)setHighlightCursorLine:(BOOL)highlightCursorLine {
    _drawingHelper.highlightCursorLine = highlightCursorLine;
}

- (BOOL)highlightCursorLine {
    return _drawingHelper.highlightCursorLine;
}

- (void)setUseNonAsciiFont:(BOOL)useNonAsciiFont {
    _drawingHelper.useNonAsciiFont = useNonAsciiFont;
    _useNonAsciiFont = useNonAsciiFont;
    [self requestDelegateRedraw];
    [self updateMarkedTextAttributes];
}

- (void)setAntiAlias:(BOOL)asciiAntiAlias nonAscii:(BOOL)nonAsciiAntiAlias {
    _drawingHelper.asciiAntiAlias = asciiAntiAlias;
    _drawingHelper.nonAsciiAntiAlias = nonAsciiAntiAlias;
    [self requestDelegateRedraw];
}

- (void)setUseBoldFont:(BOOL)boldFlag {
    _useBoldFont = boldFlag;
    [self requestDelegateRedraw];
}

- (void)setThinStrokes:(iTermThinStrokesSetting)thinStrokes {
    _thinStrokes = thinStrokes;
    [self requestDelegateRedraw];
}

- (void)setAsciiLigatures:(BOOL)asciiLigatures {
    _asciiLigatures = asciiLigatures;
    [self requestDelegateRedraw];
}

- (void)setNonAsciiLigatures:(BOOL)nonAsciiLigatures {
    _nonAsciiLigatures = nonAsciiLigatures;
    [self requestDelegateRedraw];
}

- (void)setUseItalicFont:(BOOL)italicFlag {
    _useItalicFont = italicFlag;
    [self requestDelegateRedraw];
}


- (void)setUseBoldColor:(BOOL)flag brighten:(BOOL)brighten {
    _useCustomBoldColor = flag;
    _brightenBold = brighten;
    _drawingHelper.useCustomBoldColor = flag;
    [self requestDelegateRedraw];
}

- (void)setBlinkAllowed:(BOOL)value {
    _drawingHelper.blinkAllowed = value;
    _blinkAllowed = value;
    [self requestDelegateRedraw];
}

- (void)setCursorNeedsDisplay {
    [self requestDelegateRedrawInRect:[self rectWithHalo:[self cursorFrame]]];
}

- (void)setCursorType:(ITermCursorType)value {
    _drawingHelper.cursorType = value;
    [self markCursorDirty];
}

- (NSDictionary *)markedTextAttributes {
    return _markedTextAttributes;
}

- (void)setMarkedTextAttributes:(NSDictionary *)attr {
    [_markedTextAttributes autorelease];
    _markedTextAttributes = [attr retain];
}

- (void)configureAsBrowser {
    _charWidthWithoutSpacing = 1.0;
    _charHeightWithoutSpacing = 1.0;
    _horizontalSpacing = 1.0;
    _verticalSpacing = 1.0;
    self.charWidth = 1.0;
    self.lineHeight = 1.0;
    [self didUpdateFont];
}

- (void)setFontTable:(iTermFontTable *)fontTable
   horizontalSpacing:(CGFloat)horizontalSpacing
     verticalSpacing:(CGFloat)verticalSpacing {
    if (_fontTable != nil) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PTYTextViewWillChangeFontNotification object:self];
    }

    NSSize sz = [PTYTextView charSizeForFont:fontTable.fontForCharacterSizeCalculations
                           horizontalSpacing:1.0
                             verticalSpacing:1.0];

    _charWidthWithoutSpacing = sz.width;
    _charHeightWithoutSpacing = sz.height;
    _horizontalSpacing = horizontalSpacing;
    _verticalSpacing = verticalSpacing;
    self.charWidth = ceil(_charWidthWithoutSpacing * horizontalSpacing);
    self.lineHeight = ceil(_charHeightWithoutSpacing * verticalSpacing);

    [_fontTable autorelease];
    _fontTable = [fontTable retain];
    [self didUpdateFont];
}

- (void)didUpdateFont {
    [self updateMarkedTextAttributes];

    NSScrollView* scrollview = [self enclosingScrollView];
    [scrollview setLineScroll:[self lineHeight]];
    [scrollview setPageScroll:2 * [self lineHeight]];
    [self updateNoteViewFrames];
    [self updatePortholeFrames];
    [_delegate textViewFontDidChange];

    // Refresh to avoid drawing before and after resize.
    [self refresh];
    [self requestDelegateRedraw];
}

- (void)setLineHeight:(double)aLineHeight {
    _lineHeight = ceil(aLineHeight);
    _drawingHelper.cellSize = NSMakeSize(_charWidth, _lineHeight);
    _drawingHelper.cellSizeWithoutSpacing = NSMakeSize(_charWidthWithoutSpacing, _charHeightWithoutSpacing);
}

- (void)setCharWidth:(double)width {
    _charWidth = ceil(width);
    _drawingHelper.cellSize = NSMakeSize(_charWidth, _lineHeight);
    _drawingHelper.cellSizeWithoutSpacing = NSMakeSize(_charWidthWithoutSpacing, _charHeightWithoutSpacing);
}

- (void)toggleShowTimestamps:(id)sender {
    [self.delegate textviewToggleTimestampsMode];
}

- (BOOL)mouseIsOverScroller {
    if (!self.window || !self.enclosingScrollView) {
        return NO;
    }
    const NSPoint screenLocation = [NSEvent mouseLocation];
    const NSPoint windowLocation = [self.window convertPointFromScreen:screenLocation];
    const NSPoint location = [self convertPoint:windowLocation fromView:nil];
    const CGFloat hotWidth = 22;  // A strip of this width on the right of the scrollview will be considered over the scroller.
    const NSRect scrollerRectInScrollview = NSMakeRect(NSWidth(self.enclosingScrollView.bounds) - hotWidth, 0, hotWidth, NSHeight(self.enclosingScrollView.bounds));
    const NSRect scrollerRect = [self convertRect:scrollerRectInScrollview fromView:self.enclosingScrollView];
    return NSPointInRect(location, scrollerRect);
}

- (BOOL)showTimestamps {
    switch ([self.delegate textviewTimestampsMode]) {
        case iTermTimestampsModeOverlap:
        case iTermTimestampsModeAdjacent:
            return YES;
        case iTermTimestampsModeOff:
            return NO;
        case iTermTimestampsModeHover:
            return [self mouseIsOverScroller];
    }
    return NO;
}

- (iTermTimestampsMode)timestampsMode {
    return [self.delegate textviewTimestampsMode];
}

- (void)setCursorVisible:(BOOL)cursorVisible {
    DLog(@"setCursorVisible:%@", cursorVisible ? @"true" : @"false");
    [self markCursorDirty];
    _cursorVisible = cursorVisible;
}

- (BOOL)cursorVisible {
    return _cursorVisible;
}

- (CGFloat)minimumBaselineOffset {
    return _fontTable.baselineOffset;
}

- (CGFloat)minimumUnderlineOffset {
    return _fontTable.underlineOffset;
}

- (void)setTransparency:(double)fVal {
    if (_transparency == fVal) {
        return;
    }
    _transparency = fVal;
    [self requestDelegateRedraw];
    [_delegate textViewTransparencyDidChange];
}

- (void)setTransparencyAffectsOnlyDefaultBackgroundColor:(BOOL)value {
    _drawingHelper.transparencyAffectsOnlyDefaultBackgroundColor = value;
    [self requestDelegateRedraw];
}

- (float)blend {
    return _drawingHelper.blend;
}

- (void)setBlend:(float)fVal {
    _drawingHelper.blend = MIN(MAX(0.05, fVal), 1);
    [self requestDelegateRedraw];
}

- (void)setUseSmartCursorColor:(BOOL)value {
    _drawingHelper.useSmartCursorColor = value;
}

- (BOOL)useSmartCursorColor {
    return _drawingHelper.useSmartCursorColor;
}

- (void)setHdrCursorEnabled:(BOOL)value {
    _drawingHelper.hdrCursorEnabled = value;
}

- (BOOL)hdrCursorEnabled {
    return _drawingHelper.hdrCursorEnabled;
}

- (void)setHdrCursorBrightness:(CGFloat)value {
    _drawingHelper.hdrCursorBrightness = value;
}

- (CGFloat)hdrCursorBrightness {
    return _drawingHelper.hdrCursorBrightness;
}

- (void)setHdrTextEnabled:(BOOL)value {
    if (_drawingHelper.hdrTextEnabled == value) {
        return;
    }
    _drawingHelper.hdrTextEnabled = value;
    [self requestDelegateRedraw];
}

- (BOOL)hdrTextEnabled {
    return _drawingHelper.hdrTextEnabled;
}

- (void)setHdrTextBrightness:(CGFloat)value {
    if (_drawingHelper.hdrTextBrightness == value) {
        return;
    }
    _drawingHelper.hdrTextBrightness = value;
    [self requestDelegateRedraw];
}

- (CGFloat)hdrTextBrightness {
    return _drawingHelper.hdrTextBrightness;
}

- (void)setMinimumContrast:(double)value {
    DLog(@"Text view's min contrast for delegate %p is %f", self.delegate, value);
    _drawingHelper.minimumContrast = value;
}

- (BOOL)useTransparency {
    return [_delegate textViewWindowUsesTransparency];
}

- (double)transparencyAlpha {
    if (self.window.isKeyWindow && [iTermPreferences boolForKey:kPreferenceKeyDisableTransparencyForKeyWindow]) {
        return 1;
    }
    return [self useTransparency] ? 1.0 - _transparency : 1.0;
}

#pragma mark - Focus

// This exists to work around an apparent OS bug described in issue 2690. Under some circumstances
// (which I cannot reproduce) the key window will be an NSToolbarFullScreenWindow and the iTermTerminalWindow
// will be one of the main windows. NSToolbarFullScreenWindow doesn't appear to handle keystrokes,
// so they fall through to the main window. We'd like the cursor to blink and have other key-
// window behaviors in this case.
- (BOOL)isInKeyWindow {
    if ([[self window] isKeyWindow]) {
        DLog(@"%@ is key window", self);
        return YES;
    }
    NSWindow *theKeyWindow = [[NSApplication sharedApplication] keyWindow];
    if (!theKeyWindow) {
        DLog(@"There is no key window");
        return NO;
    }
    if (!strcmp("NSToolbarFullScreenWindow", object_getClassName(theKeyWindow))) {
        DLog(@"key window is a NSToolbarFullScreenWindow, using my main window status of %d as key status",
             (int)self.window.isMainWindow);
        return [[self window] isMainWindow];
    }
    return NO;
}

#pragma mark - Blinking

- (BOOL)isCursorBlinking {
    if (_blinkingCursor &&
        [self isInKeyWindow] &&
        [_delegate textViewIsActiveSession]) {
        return YES;
    } else {
        return NO;
    }
}

#pragma mark - Refresh

// WARNING: Do not call this function directly. Call
// -[refresh] instead, as it ensures scrollback overflow
// is dealt with so that this function can dereference
// [_dataSource dirty] correctly.
- (BOOL)updateDirtyRects:(BOOL *)foundDirtyPtr haveScrolled:(BOOL)haveScrolled {
    BOOL anythingIsBlinking = NO;
    BOOL foundDirty = NO;

    // Flip blink bit if enough time has passed. Mark blinking cursor dirty
    // when it blinks.
    BOOL redrawBlink = [self shouldRedrawBlinkingObjects];
    if (redrawBlink) {
        DebugLog(@"Time to redraw blinking objects");
        if (_blinkingCursor && [self isInKeyWindow]) {
            // Blink flag flipped and there is a blinking cursor. Make it redraw.
            [self setCursorNeedsDisplay];
        }
    }
    const int width = [_dataSource width];

    // Any characters that changed selection status since the last update or
    // are blinking should be set dirty.
    anythingIsBlinking = [self _markChangedSelectionAndBlinkDirty:redrawBlink width:width];

    // Copy selection position to detect change in selected chars next call.
    [_oldSelection release];
    _oldSelection = [_selection copy];

    // Redraw lines with dirty characters
    // IMPORTANT NOTE: This only checks the mutable section of the grid, not the visible area!
    const int numberOfLines = _dataSource.numberOfLines;
    int lineStart = numberOfLines - [_dataSource height];
    int lineEnd = [_dataSource numberOfLines];
    // lineStart to lineEnd is the region that is the screen when the scrollbar
    // is at the bottom of the frame.

    long long totalScrollbackOverflow = [_dataSource totalScrollbackOverflow];
    int allDirty = [_dataSource isAllDirty] ? 1 : 0;

    VT100GridCoord cursorPosition = VT100GridCoordMake([_dataSource cursorX] - 1,
                                                       [_dataSource cursorY] - 1);
    int cursorLines[2] = { -1, -1 };
    if (_previousCursorCoord.x != cursorPosition.x ||
        _previousCursorCoord.y - totalScrollbackOverflow != cursorPosition.y) {
        DLog(@"Redraw previous cursor line (%d) and current cursor line (%d)",
             (int)(_previousCursorCoord.y - totalScrollbackOverflow),
             cursorPosition.y);
        const int previous = totalScrollbackOverflow - totalScrollbackOverflow;
        if (previous >= 0 && previous < numberOfLines) {
            cursorLines[0] = lineStart + _previousCursorCoord.y - totalScrollbackOverflow;
        } else {
            cursorLines[0] = lineStart + cursorPosition.y;
        }
        cursorLines[1] = lineStart + cursorPosition.y;

        // Set _previousCursorCoord to new cursor position
        _previousCursorCoord = VT100GridAbsCoordMake(cursorPosition.x,
                                                     cursorPosition.y + totalScrollbackOverflow);
    }

    // Remove results from dirty lines and mark parts of the view as needing display.
    NSMutableIndexSet *cleanLines = [NSMutableIndexSet indexSet];

    // We must update the margin color, which in minimal can cause the window chrome color to change.
    // That can trigger a layout pass, which is not safe to do here because it runs in a
    // side effect. So check if it would change, which is rare, and then actually modify it in the
    // next spin.
    const BOOL marginColorShouldChange = [self updateMarginColorState];
    if (marginColorShouldChange) {
        __weak __typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf updateMarginColorState];
            [weakSelf.delegate textViewMarginColorDidChange];
            [weakSelf requestDelegateRedraw];
        });
    }
    if (allDirty) {
        foundDirty = YES;
        DLog(@"allDirty=YES");
        const NSRange range = NSMakeRange(lineStart + totalScrollbackOverflow,
                                          lineEnd - lineStart);
        [_findOnPageHelper removeHighlightsInRange:range];
        [_findOnPageHelper removeSearchResultsInRange:range];
        [self requestDelegateRedraw];
    } else {
        // A screen scroll shifts -virtualOffset, which is the translation we
        // use to convert between PTYTextView coordinates (used by per-line
        // invalidation) and the legacy view's coordinate space (used by AppKit's
        // dirty tracking). Any pending small dirty rect that was enqueued before
        // the scroll is still sitting in the legacy view at its pre-scroll
        // legacy-coord y, but -drawRect: would translate it back using the new
        // virtualOffset and ask the helper to repaint a different PTYTextView
        // row. Lines that scrolled into a new screen position aren't marked
        // dirty by VT100Grid either. Force a full redraw so AppKit unions it
        // with anything already pending and the visible area is reconciled.
        //
        // The highlight/search-result bookkeeping stays per-line: a scroll
        // shifts pixels but absolute-line keys in iTermFindOnPageHelper are
        // unaffected, so wiping the whole grid range here would drop matches
        // on lines that merely moved up the screen.
        if (haveScrolled) {
            DLog(@"haveScrolled=YES");
            [self requestDelegateRedraw];
        }
        for (int y = lineStart; y < lineEnd; y++) {
            VT100GridRange range = [_dataSource dirtyRangeForLine:y - lineStart];
            if (y == cursorLines[0] || y == cursorLines[1]) {
                range = VT100GridRangeMake(0, width);
            }
            if (range.length > 0) {
                DLog(@"Line %d is dirty", y);
                foundDirty = YES;
                // TODO: It would be more correct to remove all search results from this point down and reset the cursor location to the start of the first dirty line. The tail find's start position can be after some of the dirty cells causing them not to be searched.
                [_findOnPageHelper removeHighlightsInRange:NSMakeRange(y + totalScrollbackOverflow, 1)];
                [_findOnPageHelper removeSearchResultsInRange:NSMakeRange(y + totalScrollbackOverflow, 1)];
                // No per-line invalidation needed if we already requested a
                // full redraw above; AppKit's dirty rect is the full bounds.
                if (!haveScrolled) {
                    [self setNeedsDisplayOnLine:y];
                }
            } else if (!haveScrolled) {
                [cleanLines addIndex:y - lineStart];
            }
        }
        // suppressDrawing is set while the Metal renderer draws. The Metal renderer redraws whole
        // frames, so only the legacy renderer, which redraws line by line, needs a full redraw
        // when placeholders may have moved.
        if (foundDirty && !haveScrolled && !_suppressDrawing &&
            [iTermKittyPlaceholderAnchors refreshNeedsFullRedrawWithDraws:[_dataSource kittyImageDraws] ?: @[]]) {
            // A kitty image placed by Unicode placeholders may have moved with them.
            [self requestDelegateRedraw];
        }
    }

    // Always mark the IME as needing to be drawn to keep things simple.
    if ([self hasMarkedText]) {
        [self invalidateInputMethodEditorRect];
    }

    if (foundDirty) {
        // Dump the screen contents
        DLog(@"Found dirty with delegate %@", _delegate);
        DLog(@"\n%@", [_dataSource debugString]);
    } else {
        DLog(@"Nothing dirty found, delegate=%@", _delegate);
    }

    // Unset the dirty bit for all chars.
    DebugLog(@"updateDirtyRects resetDirty");
    [_dataSource resetDirty];

    if (foundDirty) {
        DLog(@"updateDirtyRects found dirty characters");
        [_dataSource saveToDvr:cleanLines];
        [_delegate textViewInvalidateRestorableState];
        [_delegate textViewDidFindDirtyRects];
    }

    if (foundDirty && [_dataSource shouldSendContentsChangedNotification]) {
        [_delegate textViewPostTabContentsChangedNotification];
    }

    // If you're viewing the scrollback area and it contains an animated gif it will need
    // to be redrawn periodically. The set of animated lines is added to while drawing and then
    // reset here.
    NSIndexSet *animatedLines = [_dataSource animatedLines];
    [animatedLines enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        [self setNeedsDisplayOnLine:idx];
    }];
    [_dataSource resetAnimatedLines];

    if (foundDirtyPtr) {
        *foundDirtyPtr = foundDirty;
    }
    return _blinkAllowed && anythingIsBlinking;
}

- (NSColor *)colorForMargins {
    if (!_marginColor.enabled) {
        return nil;
    }
    const VT100MarginColor defaultBg = {
        .enabled = YES,
        .bgColorCode = 0,
        .bgGreen = 0,
        .bgBlue = 0,
        .bgColorMode = ColorModeAlternate,
    };
    if (VT100MarginColorsEqual(&defaultBg, &_marginColor)) {
        return nil;
    }
    NSColor *unprocessed = [self colorForCode:_marginColor.bgColorCode
                                        green:_marginColor.bgGreen
                                         blue:_marginColor.bgBlue
                                    colorMode:_marginColor.bgColorMode
                                         bold:NO
                                        faint:NO
                                 isBackground:YES];
    return [_colorMap processedBackgroundColorForBackgroundColor:unprocessed];
}

- (BOOL)updateMarginColorState {
    const BOOL enabledInSettings = [iTermAdvancedSettingsModel extendBackgroundColorIntoMargins];
    const VT100MarginColor before = _marginColor;
    if (!_marginColorAllowed || !enabledInSettings) {
        _marginColor.enabled = NO;
    } else {
        _marginColor = [self desiredMarginColor];
    }
    if (!VT100MarginColorsEqual(&before, &_marginColor)) {
        return YES;
    } else {
        return NO;
    }
}

- (BOOL)updateMarginColor {
    if ([self updateMarginColorState]) {
        [self.delegate textViewMarginColorDidChange];
        return YES;
    } else {
        return NO;
    }
}

// Unconditionally set _marginColor to the currently correct value.
- (VT100MarginColor)desiredMarginColor {
    const int width = _dataSource.width;
    const int height = _dataSource.height;

    if (!_marginColorWidthBuffer) {
        _marginColorWidthBuffer = [[NSMutableData alloc] init];
    }
    if (!_marginColorTwiceHeightBuffer) {
        _marginColorTwiceHeightBuffer = [[NSMutableData alloc] init];
    }
    _marginColorWidthBuffer.length = sizeof(screen_char_t) * (width + 1);
    _marginColorTwiceHeightBuffer.length = sizeof(screen_char_t) * height * 2;

    // Collect the colors of the leftmost and rightmost cells on each row into values buffer.
    screen_char_t *buffer = (screen_char_t *)_marginColorWidthBuffer.mutableBytes;
    screen_char_t *values = (screen_char_t *)_marginColorTwiceHeightBuffer.mutableBytes;
    const NSRange visibleLines = [self visibleRelativeRange];
    int numValues = 0;
    for (NSInteger i = 0; i < visibleLines.length; i++) {
        const int line = i + visibleLines.location;
        const screen_char_t *chars = [_dataSource getLineAtIndex:line withBuffer:buffer];
        values[numValues++] = chars[0];
        values[numValues++] = chars[width - 1];
    }

    // Is any given background color at least 90% prevalent?
    screen_char_t dominant = { 0 };
    if ([self findDominantBackgroundColorInCharacters:values count:numValues threshold:0.8 dominantColor:&dominant]) {
        // Yes! Set the margin color.
        return (VT100MarginColor){
            .enabled = YES,
            .bgColorCode = dominant.backgroundColor,
            .bgGreen = dominant.bgGreen,
            .bgBlue = dominant.bgBlue,
            .bgColorMode = dominant.backgroundColorMode
        };
    }
    // No. Do not change the margin color.
    return (VT100MarginColor){
        .enabled = NO
    };
}

- (BOOL)findDominantBackgroundColorInCharacters:(const screen_char_t *)values
                                          count:(int)numValues
                                      threshold:(double)minFraction
                                  dominantColor:(out screen_char_t *)dominantColor {
    if (numValues == 0) {
        return false;
    }

    // Boyer-Moore majority vote: quickly determine if some value occurs at least 50% of the time.
    screen_char_t candidate = {0};
    int counter = 0;

    for (int i = 0; i < numValues; i += 1) {
        if (counter == 0) {
            candidate = values[i];
            counter = 1;
            continue;
        }
        if (BackgroundColorsEqual(candidate, values[i])) {
            ++counter;
        } else {
            --counter;
        }
    }

    /* 2nd pass: confirm required fraction dominance */
    int freq = 0;
    for (size_t i = 0; i < numValues; ++i) {
        if (BackgroundColorsEqual(candidate, values[i])) {
            ++freq;
        }
    }

    const int threshold = ceil(numValues * minFraction);
    if (freq >= threshold) {
        *dominantColor = candidate;
        return YES;
    }
    return NO;
}

- (void)searchForVisibleBlocks {
    BOOL hadVisibleBlock = _haveVisibleBlock;
    _haveVisibleBlock = NO;
    const NSRange visibleLines = [self visibleRelativeRange];
    for (NSInteger i = 0; i < visibleLines.length; i++) {
        NSDictionary<NSNumber *, iTermExternalAttribute *> *attrs = [[self.dataSource externalAttributeIndexForLine:visibleLines.location + i] attributes];
        if (attrs[@0].blockIDList != nil) {
            _haveVisibleBlock = YES;
        }
    }
    if (hadVisibleBlock != _haveVisibleBlock) {
        DLog(@"Have visible blocks did change");
        [self.delegate textViewHaveVisibleBlocksDidChange];
    }
}

// NOTE: May return a negative Y origin.
- (NSRect)rect:(NSRect)rect minusRows:(long long)rows {
    NSScrollView *scrollView = [self enclosingScrollView];
    const CGFloat amount = [scrollView verticalLineScroll] * rows;
    NSRect scrollRect = rect;
    scrollRect.origin.y -= amount;
    return scrollRect;
}

- (void)handleScrollbackOverflow:(int)scrollbackOverflow userScroll:(BOOL)userScroll {
    // Keep correct selection highlighted
    [_selection scrollbackOverflowDidChange];
    [_oldSelection scrollbackOverflowDidChange];

    // Keep the user's current scroll position.
    BOOL canSkipRedraw = NO;
    if (userScroll) {
        // NOTE: visibleRect and documentVisibleRect differ by the size of the top margin.
        // visibleRect.origin.y == documentVisible.rect.origin.y - VMARGIN
        NSRect scrollRect = [self rect:self.visibleRect minusRows:scrollbackOverflow];
        if (scrollRect.origin.y < 0) {
            scrollRect.origin.y = 0;
        } else {
            // No need to redraw the whole screen because nothing is
            // changing because of the scroll.
            canSkipRedraw = YES;
        }
        const NSRect previous = self.enclosingScrollView.documentVisibleRect;
        [self scrollRectToVisible:scrollRect];
        DLog(@"handleScrollbackOverflow:%@ visibleRect %@ -> %@",
             @(scrollbackOverflow),
             NSStringFromRect(previous),
             NSStringFromRect(scrollRect));
    }

    // NOTE: I used to use scrollRect:by: here, and it is faster, but it is
    // absolutely a lost cause as far as correctness goes. When drawRect
    // gets called it needs to take that scrolling (which would happen
    // immediately when scrollRect:by: gets called) into account. Good luck
    // getting that right. I don't *think* it's a meaningful performance issue.
    // Because of a bug, we were always drawing the whole screen anyway. And if
    // the screen has scrolled by less than its height, input is coming in
    // slowly anyway.
    if (!canSkipRedraw) {
        [self requestDelegateRedraw];
    }

    // Move subviews up
    [self updateNoteViewFrames];
    [self updatePortholeFrames];

    // Update find on page
    [_findOnPageHelper overflowAdjustmentDidChange];

    AccLog(@"Post notification: row count changed");
    NSAccessibilityPostNotification(self, NSAccessibilityRowCountChangedNotification);
}

// Posts a VoiceOver announcement with HIGH priority.
// target controls whether VoiceOver associates the announcement with the text
// view's cursor (self) or the application (NSApp). Deletion uses self; output
// uses NSApp to avoid cursor-position interference.
- (void)accessibilityAnnounce:(NSString *)text target:(id)target {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:
        [NSCharacterSet it_accessibilityTrimCharacterSet]];
    if (trimmed.length == 0) {
        return;
    }
    AccLog(@"Announcing: %@", trimmed);
    NSDictionary *info = @{
        NSAccessibilityAnnouncementKey: trimmed,
        NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh)
    };
    NSAccessibilityPostNotificationWithUserInfo(
        target,
        NSAccessibilityAnnouncementRequestedNotification,
        info);
}

- (void)accessibilityAnnounceDeletedText:(NSString *)text {
    [self accessibilityAnnounce:text target:self];
}

// Builds a string from a screen line where index i = cell i.
// Complex chars use their first codepoint; nulls and private chars become spaces.
- (NSString *)accessibilityStringForScreenLine:(const screen_char_t *)line
                                        length:(int)length {
    NSMutableString *result = [NSMutableString stringWithCapacity:length];
    for (int i = 0; i < length; i++) {
        if (line[i].image ||
            line[i].code == 0 ||
            (line[i].code >= ITERM2_PRIVATE_BEGIN && line[i].code <= ITERM2_PRIVATE_END)) {
            [result appendString:@" "];
        } else {
            [result appendString:(ScreenCharToStr(&line[i]) ?: @" ")];
        }
    }
    return result;
}

// Returns a trimmed string for the line at getLineAtIndex: index, or nil if out of bounds.
- (NSString *)accessibilityTrimmedStringForLineAtIndex:(int)lineIndex {
    if (lineIndex < 0 || lineIndex >= [_dataSource numberOfLines]) {
        return nil;
    }
    ScreenCharArray *sca = [_dataSource screenCharArrayForLine:lineIndex];
    NSString *result = [self accessibilityStringForScreenLine:sca.line length:sca.length];
    return [result stringByTrimmingCharactersInSet:
        [NSCharacterSet it_accessibilityTrimCharacterSet]];
}

- (void)accessibilityClearPendingOutputState {
    [_accessibilityPendingOutputStartAbsY release];
    _accessibilityPendingOutputStartAbsY = nil;
    [_accessibilityPendingOutputCursorLineString release];
    _accessibilityPendingOutputCursorLineString = nil;
}

+ (NSArray<NSString *> *)accessibilityAnnouncementLinesForTrimmedLines:(NSArray<NSString *> *)trimmedLines
                                                     firstAbsoluteLine:(long long)firstAbsoluteLine
                                                       oldAbsoluteCursorY:(long long)oldAbsoluteCursorY
                                                     oldCursorLineString:(NSString *)oldCursorLineString {
    NSString *oldTrimmed = [oldCursorLineString stringByTrimmingCharactersInSet:
        [NSCharacterSet it_accessibilityTrimCharacterSet]];
    // Remove the command line from the output if it appears at the expected position.
    NSMutableArray<NSString *> *lines = [[trimmedLines mutableCopy] autorelease];
    const long long cmdIndex = oldAbsoluteCursorY - firstAbsoluteLine;
    if (cmdIndex >= 0 && cmdIndex < (long long)lines.count &&
        oldTrimmed.length > 0 &&
        [lines[cmdIndex] isEqualToString:oldTrimmed]) {
        [lines replaceObjectAtIndex:cmdIndex withObject:@""];
    }
    return [lines mapWithBlock:^NSString *(NSString *line) {
        return line.length > 0 ? line : nil;
    }];
}

- (void)accessibilityAnnounceNewOutputAfterSettle {
    AccLog(@"accessibilityAnnounceNewOutputAfterSettle called, pendingStartAbsY=%@", _accessibilityPendingOutputStartAbsY);
    if (!_accessibilityPendingOutputStartAbsY) {
        return;
    }
    const long long absCursorY = ([_dataSource cursorY] - 1 +
                                  [_dataSource numberOfScrollbackLines] +
                                  [_dataSource totalScrollbackOverflow]);
    const long long oldAbsY = _accessibilityPendingOutputStartAbsY.longLongValue;
    const long long overflow = [_dataSource totalScrollbackOverflow];

    const long long lastAbsY = absCursorY - 1;

    // Cap the announcement to the most recent N lines. Very large bursts
    // (e.g. `cat largefile`) used to read every line out of the LineBuffer
    // and then hand VoiceOver a multi-MB string that it would silently drop
    // or truncate anyway. Clamping to the tail keeps the speech queue useful
    // and bounds the work done in the LineBuffer read loop. VoiceOver users
    // can still navigate to earlier lines via the regular accessibility
    // text APIs.
    static const long long kMaxAccessibilityAnnounceLines = 256;
    long long firstAbsY = oldAbsY;
    if (lastAbsY - firstAbsY + 1 > kMaxAccessibilityAnnounceLines) {
        firstAbsY = lastAbsY - kMaxAccessibilityAnnounceLines + 1;
        // Passing the capped firstAbsY to
        // +accessibilityAnnouncementLinesForTrimmedLines: makes cmdIndex
        // (oldAbsoluteCursorY - firstAbsoluteLine) negative, so the
        // cmd-line strip is naturally skipped (the original cmd line is no
        // longer in the array).
    }

    AccLog(@"Output settle: firstAbsY=%lld lastAbsY=%lld cursorAbsY=%lld overflow=%lld", firstAbsY, lastAbsY, absCursorY, overflow);

    // When firstAbsY > lastAbsY (e.g. a bare clear) the loop collects nothing and no
    // announcement is made, but the clear+refresh tail below must still run.
    NSMutableArray<NSString *> *trimmedLines = [NSMutableArray array];
    for (long long absLine = firstAbsY; absLine <= lastAbsY; absLine++) {
        int relativeIndex = (int)(absLine - overflow);
        NSString *line = [self accessibilityTrimmedStringForLineAtIndex:relativeIndex] ?: @"";
        AccLog(@"  line[%d] (abs %lld): \"%@\"", relativeIndex, absLine, line);
        [trimmedLines addObject:line];
    }

    NSArray<NSString *> *outputLines =
        [PTYTextView accessibilityAnnouncementLinesForTrimmedLines:trimmedLines
                                                 firstAbsoluteLine:firstAbsY
                                                   oldAbsoluteCursorY:oldAbsY
                                                 oldCursorLineString:_accessibilityPendingOutputCursorLineString];
    AccLog(@"Filtered %@ lines down to %@ (oldCursorLine=\"%@\")", @(trimmedLines.count), @(outputLines.count), _accessibilityPendingOutputCursorLineString);
    if (outputLines.count > 0) {
        [self accessibilityAnnounce:[outputLines componentsJoinedByString:@"\n"] target:NSApp];
    }

    [self accessibilityClearPendingOutputState];

    // Must come after the announcement so VoiceOver does not read the prompt line
    // first — the same premature read the in-burst suppression in
    // -refreshAccessibility exists to prevent.
    [self accessibilityPostSettleContentRefresh];
}

// Refresh VoiceOver's cached content after an output burst settles so an active
// QuickNav interaction can reach the new text. Value-changed alone updates the cached
// text but VoiceOver does not extend its navigable model until the accompanying
// selected-text-changed arrives (the same pair -refreshAccessibility posts when not
// suppressed). Do not post NSAccessibilityLayoutChangedNotification here: with
// NSAccessibilityUIElementsKey it directs VoiceOver to move its cursor to the listed
// element, relocating the user's review cursor to the top of the terminal.
- (void)accessibilityPostSettleContentRefresh {
    AccLog(@"Post notification: value changed + selected text changed (post-settle)");
    NSAccessibilityPostNotification(self, NSAccessibilityValueChangedNotification);
    NSAccessibilityPostNotification(self, NSAccessibilitySelectedTextChangedNotification);
}

// Update accessibility, to be called periodically.
- (void)refreshAccessibility {
    const long long absCursorY = ([_dataSource cursorY] - 1 +
                                  [_dataSource numberOfScrollbackLines] +
                                  [_dataSource totalScrollbackOverflow]);
    const long long oldAbsY = _lastAccessibiltyAbsoluteCursorY;

    // Detect text deletion and announce for VoiceOver.
    // This must run BEFORE posting NSAccessibilityValueChangedNotification,
    // otherwise VoiceOver reads the character at cursor ("space") before
    // hearing our announcement of the deleted text.
    BOOL announcedDeletion = NO;
    const int newCursorX = [_dataSource cursorX];  // 1-based
    iTermLocatedString *newLocatedString = nil;

    if (_lastAccessibilityCursorLineLocatedString &&
        oldAbsY == absCursorY) {
        newLocatedString = [self accessibilityLocatedStringForCursorLine];
        NSString *deletedText = [self accessibilityDetectDeletionWithOldCursorX:_lastAccessibilityCursorX
                                                                     newCursorX:newCursorX
                                                              oldLocatedString:_lastAccessibilityCursorLineLocatedString
                                                              newLocatedString:newLocatedString];
        if (deletedText) {
            [self accessibilityAnnounceDeletedText:deletedText];
            announcedDeletion = YES;
        }
    }

    // Output often arrives across multiple rapid refresh cycles, so defer the
    // read until the cursor has stopped moving down for a short period.
    const BOOL cursorMovedDown = (!announcedDeletion &&
                                  _accessibilityPreviousRefreshAbsY > 0 &&
                                  absCursorY > _accessibilityPreviousRefreshAbsY);
    BOOL outputAnnouncementPending = (_accessibilityPendingOutputStartAbsY != nil);

    // If the cursor moved UP while output is pending, the user is likely
    // reviewing history (Ctrl+L, clear, reverse-i-search) rather than
    // reading fresh output. Cancel the pending announcement.
    if (outputAnnouncementPending &&
        _accessibilityPreviousRefreshAbsY > 0 &&
        absCursorY < _accessibilityPreviousRefreshAbsY) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(accessibilityAnnounceNewOutputAfterSettle)
                                                   object:nil];
        [self accessibilityClearPendingOutputState];
        outputAnnouncementPending = NO;
    }

    if (cursorMovedDown && oldAbsY > 0) {
        if (!outputAnnouncementPending) {
            [_accessibilityPendingOutputStartAbsY release];
            _accessibilityPendingOutputStartAbsY = [@(oldAbsY) retain];
            [_accessibilityPendingOutputCursorLineString release];
            _accessibilityPendingOutputCursorLineString =
                [_lastAccessibilityCursorLineLocatedString.string copy];
        }
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(accessibilityAnnounceNewOutputAfterSettle)
                                                   object:nil];
        [self performSelector:@selector(accessibilityAnnounceNewOutputAfterSettle)
                   withObject:nil
                   afterDelay:0.15];
        outputAnnouncementPending = YES;
    }

    // Skip generic value-changed and selected-text-changed notifications while
    // output is pending or deletion was announced. Those are what cause
    // VoiceOver to read the current prompt-space before the deferred output
    // announcement.
    if (!announcedDeletion && !outputAnnouncementPending) {
        AccLog(@"Post notification: value changed");
        NSAccessibilityPostNotification(self, NSAccessibilityValueChangedNotification);
    }

    if (newCursorX != _lastAccessibilityCursorX ||
        absCursorY != oldAbsY) {
        if (!announcedDeletion) {
            if (!outputAnnouncementPending) {
                AccLog(@"Post notification: selected text changed (cursor is now at (%@,%@))", @(_dataSource.cursorX), @(_dataSource.cursorY));
                NSAccessibilityPostNotification(self, NSAccessibilitySelectedTextChangedNotification);
            }
            // Keep row/column notifications flowing so VoiceOver's cursor
            // state stays current even while output is pending.
            AccLog(@"Post notification: selected row changed");
            NSAccessibilityPostNotification(self, NSAccessibilitySelectedRowsChangedNotification);
            AccLog(@"Post notification: selected columns changed");
            NSAccessibilityPostNotification(self, NSAccessibilitySelectedColumnsChangedNotification);
        }
        _lastAccessibilityCursorX = newCursorX;
        _lastAccessibiltyAbsoluteCursorY = absCursorY;
        if (UAZoomEnabled()) {
            CGRect selectionRect = NSRectToCGRect(
                [self.window convertRectToScreen:[self convertRect:[self cursorFrame] toView:nil]]);
            selectionRect = [self accessibilityConvertScreenRect:selectionRect];
            UAZoomChangeFocus(&selectionRect, &selectionRect, kUAZoomFocusTypeInsertionPoint);
        }
    }

    // Store cursor line for next refresh cycle.
    if (!newLocatedString) {
        newLocatedString = [self accessibilityLocatedStringForCursorLine];
    }
    [_lastAccessibilityCursorLineLocatedString autorelease];
    _lastAccessibilityCursorLineLocatedString = [newLocatedString retain];
    _accessibilityPreviousRefreshAbsY = absCursorY;
}

// This is called periodically. It updates the frame size, scrolls if needed, ensures selections
// and subviews are positioned correctly in case things scrolled
//
// Returns YES if blinking text or cursor was found.
- (BOOL)refresh {
    DLog(@"PTYTextView refresh called with delegate %@", _delegate);
    if (_dataSource == nil || _delegate == nil || _inRefresh) {
        return YES;
    }
    // Get the number of lines that have disappeared if scrollback buffer is full.
    _inRefresh = YES;
    const VT100SyncResult syncResult = [self.delegate textViewWillRefresh];
    _inRefresh = NO;

    return [self refreshAfterSync:syncResult];
}

- (BOOL)refreshAfterSync:(VT100SyncResult)syncResult {
    DLog(@"PTYTextView refreshAfterSync called with delegate %@", _delegate);
    if (_dataSource == nil || _delegate == nil || _inRefresh) {
        return YES;
    }

    const int scrollbackOverflow = syncResult.overflow;
    const BOOL frameDidChange = [_delegate textViewResizeFrameIfNeeded];

    assert(_delegate != nil);

    // Perform adjustments if lines were lost from the head of the buffer.
    BOOL userScroll = [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) userScroll];
    if (scrollbackOverflow > 0) {
        // -selectionDidChange might get called here, which calls -refresh.
        // Keeping this function safely reentrant is just too difficult.
        _inRefresh = YES;
        [self handleScrollbackOverflow:scrollbackOverflow userScroll:userScroll];
        _inRefresh = NO;
    }

    // Scroll to the bottom if needed.
    if (!userScroll) {
        iTermMetalClipView *clipView = [iTermMetalClipView castFrom:self.enclosingScrollView.contentView];
        [clipView performBlockWithoutShowingOverlayScrollers:^{
            [self scrollEnd];
        }];
    }

    if ([[self subviews] count]) {
        // TODO: Why update notes not in this textview?
        [[NSNotificationCenter defaultCenter] postNotificationName:PTYNoteViewControllerShouldUpdatePosition
                                                            object:nil];
        // Not sure why this is needed, but for some reason this view draws over its subviews.
        for (NSView *subview in [self subviews]) {
            [subview setNeedsDisplay:YES];
        }
    }

    [_delegate textViewDidRefresh];

    // See if any characters are dirty and mark them as needing to be redrawn.
    // Return if anything was found to be blinking.
    __block BOOL foundBlink = NO;
    const BOOL contentShifted = (scrollbackOverflow > 0 || frameDidChange || syncResult.haveScrolled);
    __block BOOL contentChanged = contentShifted;
    [self.dataSource performBlockWithSavedGrid:^(id<PTYTextViewSynchronousUpdateStateReading>  _Nullable state) {
        BOOL foundDirty = NO;
        foundBlink = [self updateDirtyRects:&foundDirty haveScrolled:syncResult.haveScrolled] || [self isCursorBlinking];
        contentChanged = contentChanged || foundDirty;
        // Update accessibility.
        if (foundDirty) {
            [self refreshAccessibility];
        }
        [self searchForVisibleBlocks];
    }];
    [_webQuickLook refreshedWithContentShifted:contentShifted changed:contentChanged];
    if (scrollbackOverflow > 0 || frameDidChange) {
        // Need to redraw locations of search results.
        [self.delegate textViewFindOnPageLocationsDidChange];
    }

    if (_needsUpdateSubviewFrames) {
        [self updateSubviewFrames];
    }
    [self reloadHoverButtons];
    DLog(@"Refresh returning. Frame is now %@", NSStringFromRect(self.frame));
    return foundBlink;
}

- (void)reloadHoverButtons {
    const NSPoint screenPoint = [NSEvent mouseLocation];
    const VT100GridCoord coord = [self coordForMouseLocation:screenPoint];
    if (VT100GridCoordIsValid(coord)) {
        BOOL changed = NO;
        [self updateHoverButtonsForLine:coord.y changed:&changed];
    } else {
        _hoverBlockFoldButton = nil;
    }
}

- (NSString *)foldableBlockIDOnLine:(int)line {
    NSDictionary<NSNumber *, iTermExternalAttribute *> *attrs = [[self.dataSource externalAttributeIndexForLine:line] attributes];
    NSString *block = [[attrs[@0].blockIDList componentsSeparatedByString:iTermExternalAttributeBlockIDDelimiter] firstObject];
    return block;
}

- (NSString *)updateHoverButtonsForLine:(int)line changed:(out BOOL *)changedPtr {
    NSString *block = [self foldableBlockIDOnLine:line];
    const VT100GridCoordRange coordRange = [_dataSource rangeOfBlockWithID:block];
    NSRange absLineRange;
    if (VT100GridCoordIsValid(coordRange.start) && VT100GridCoordIsValid(coordRange.end)) {
        const VT100GridAbsCoordRange absCoordRange = VT100GridAbsCoordRangeFromCoordRange(coordRange, _dataSource.totalScrollbackOverflow);
        absLineRange = NSMakeRange(absCoordRange.start.y,
                                   absCoordRange.end.y - absCoordRange.start.y + 1);
    } else {
        absLineRange = NSMakeRange(NSNotFound, 0);
    }
    // As a side effect update the current blockCopyButton.
    [self updateHoverButtonsForBlockID:block
                                onLine:line
                          absLineRange:absLineRange
                               changed:changedPtr];
    return block;
}

- (void)updateHoverButtonsForBlockID:(NSString *)block
                              onLine:(int)line
                        absLineRange:(NSRange)absLineRange
                             changed:(out BOOL *)changedPtr {
    *changedPtr = NO;
    if (!block) {
        if (_hoverBlockCopyButton != nil || _hoverBlockFoldButton != nil) {
            *changedPtr = YES;
        }
        _hoverBlockCopyButton = nil;
        _hoverBlockFoldButton = nil;
    } else {
        if (![_hoverBlockCopyButton.blockID isEqualToString:block]) {
            *changedPtr = YES;
            [self makeBlockCopyButtonForLine:line block:block];
        }
        [self makeOrUpdateBlockFoldButtonForLine:line
                                           block:block
                                    absLineRange:absLineRange
                                         changed:changedPtr];
    }
}

- (void)makeBlockCopyButtonForLine:(int)line block:(NSString *)block {
    int i = line;
    while (i > 0 && [[self blockIDsOnLine:i - 1] containsObject:block]) {
        i -= 1;
    }
    _hoverBlockCopyButton = [[iTermTerminalCopyButton alloc] initWithID:-1
                                                                blockID:block
                                                                   mark:nil
                                                                   absY:@(i + _dataSource.totalScrollbackOverflow)
                                                                tooltip:NSLocalizedStringWithDefaultValue(@"PTYTextView.CopyBlockTooltip", nil, [NSBundle mainBundle], @"Copy block to clipboard", @"Tooltip for the button that copies a block to the clipboard")];
    _hoverBlockCopyButton.isFloating = YES;
    __weak __typeof(self) weakSelf = self;
    const long long offset = _dataSource.totalScrollbackOverflow;
    _hoverBlockCopyButton.action = ^(NSPoint locationInWindow) {
        [weakSelf copyBlock:block absLine:line+offset screenCoordinate:[NSEvent mouseLocation]];
    };
}

- (void)makeOrUpdateBlockFoldButtonForLine:(int)line
                                     block:(NSString *)block
                              absLineRange:(NSRange)absLineRange
                                   changed:(out BOOL *)changedPtr {
    id<iTermFoldMarkReading> foldMark = [[self.dataSource foldMarksInRange:VT100GridRangeMake(line, 1)] firstObject];
    const BOOL wasFolded = foldMark != nil;
    int i = line;
    while (i > 0 && [[self blockIDsOnLine:i - 1] containsObject:block]) {
        i -= 1;
    }
    if (absLineRange.length < 3 && !wasFolded) {
        if (!_hoverBlockFoldButton) {
            return;
        }
        _hoverBlockFoldButton = nil;
        *changedPtr = YES;
        return;
    }
    if (_hoverBlockFoldButton) {
        const BOOL remake = [self updateHoverBlockFoldButtonWithBlock:block
                                                                absY:i + _dataSource.totalScrollbackOverflow
                                                              folded:wasFolded
                                                        absLineRange:absLineRange
                                                             changed:changedPtr];
        if (!remake) {
            return;
        }
    }
    *changedPtr = YES;
    _hoverBlockFoldButton = [[iTermTerminalFoldBlockButton alloc] initWithID:-1
                                                                     blockID:block
                                                                        mark:nil
                                                                        absY:@(i + _dataSource.totalScrollbackOverflow)
                                                             currentlyFolded:wasFolded
                                                                absLineRange:absLineRange];
    _hoverBlockFoldButton.isFloating = YES;
    __weak __typeof(self) weakSelf = self;
    _hoverBlockFoldButton.action = ^(NSPoint locationInWindow) {
        if (wasFolded) {
            [weakSelf unfoldBlock:block];
        } else {
            [weakSelf foldBlock:block];
        }
        [weakSelf refresh];
    };
}

- (BOOL)updateHoverBlockFoldButtonWithBlock:(NSString *)block
                                       absY:(long long)absY
                                     folded:(BOOL)folded
                               absLineRange:(NSRange)absLineRange
                                    changed:(out BOOL *)changedPtr {
    if (![_hoverBlockCopyButton.blockID isEqualToString:block] ||
        _hoverBlockFoldButton.folded != folded ||
        !NSEqualRanges(_hoverBlockFoldButton.absLineRange, absLineRange)) {
        return YES;
    }
    _hoverBlockFoldButton.absY = @(absY);
    return NO;
}

- (void)updateSubviewFrames {
    if (_inRefresh) {
        _needsUpdateSubviewFrames = YES;
        return;
    }
    _needsUpdateSubviewFrames = NO;
    [self updateNoteViewFrames];
    [self updatePortholeFrames];
    [self requestDelegateRedraw];
}

- (void)markCursorDirty {
    DLog(@"Cursor marked dirty. Schedule redraw.");
    [self requestDelegateRedraw];
}

- (BOOL)shouldRedrawBlinkingObjects {
    // Time to redraw blinking text or cursor?
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    double timeDelta = now - _timeOfLastBlink;
    if (timeDelta >= [iTermAdvancedSettingsModel timeBetweenBlinks]) {
        _drawingHelper.blinkingItemsVisible = !_drawingHelper.blinkingItemsVisible;
        _timeOfLastBlink = now;
        return YES;
    } else {
        return NO;
    }
}

- (BOOL)_markChangedSelectionAndBlinkDirty:(BOOL)redrawBlink width:(int)width {
    BOOL anyBlinkers = NO;
    // Visible chars that have changed selection status are dirty
    // Also mark blinking text as dirty if needed
    int lineStart = ([self visibleRect].origin.y + [iTermPreferences topBottomMargins]) / _lineHeight;  // add VMARGIN because stuff under top margin isn't visible.
    int lineEnd = ceil(([self visibleRect].origin.y + [self visibleRect].size.height - [self excess]) / _lineHeight);
    if (lineStart < 0) {
        lineStart = 0;
    }
    if (lineEnd > [_dataSource numberOfLines]) {
        lineEnd = [_dataSource numberOfLines];
    }
    NSArray<ScreenCharArray *> *lines = nil;
    if (_blinkAllowed) {
        lines = [_dataSource linesInRange:NSMakeRange(lineStart, lineEnd - lineStart)];
    }
    const NSInteger numLines = lines.count;
    DLog(@"Visible lines are [%d,%d)", lineStart, lineEnd);
    for (int y = lineStart, i = 0; y < lineEnd; y++, i++) {
        if (_blinkAllowed && i < numLines) {
            // First, mark blinking chars as dirty.
            const screen_char_t *theLine = lines[i].line;
            for (int x = 0; x < lines[i].length; x++) {
                const BOOL charBlinks = theLine[x].blink;
                anyBlinkers |= charBlinks;
                const BOOL blinked = redrawBlink && charBlinks;
                if (blinked) {
                    if (gDebugLogging) {
                        DLog(@"Found blinking char on line %d", y);
                    }
                    [self setNeedsDisplayOnLine:y];
                    break;
                }
            }
        }

        // Now mark chars whose selection status has changed as needing display.
        const long long overflow = _dataSource.totalScrollbackOverflow;
        NSIndexSet *areSelected = [_selection selectedIndexesOnAbsoluteLine:y + overflow];
        NSIndexSet *wereSelected = [_oldSelection selectedIndexesOnAbsoluteLine:y + overflow];
        if (![areSelected isEqualToIndexSet:wereSelected]) {
            // Just redraw the whole line for simplicity.
            if (gDebugLogging) {
                DLog(@"found selection change on line %d", y);
            }
            [self setNeedsDisplayOnLine:y];
        }
    }
    return anyBlinkers;
}

#pragma mark - Selection

- (SmartMatch *)smartSelectAtX:(int)x
                             y:(int)y
                            to:(VT100GridWindowedRange *)range
              ignoringNewlines:(BOOL)ignoringNewlines
                actionRequired:(BOOL)actionRequired
               respectDividers:(BOOL)respectDividers {
    VT100GridAbsWindowedRange absRange;
    const long long overflow = _dataSource.totalScrollbackOverflow;
    SmartMatch *match = [_urlActionHelper smartSelectAtAbsoluteCoord:VT100GridAbsCoordMake(x, y + overflow)
                                                                  to:&absRange
                                                    ignoringNewlines:ignoringNewlines
                                                      actionRequired:actionRequired
                                                     respectDividers:respectDividers];
    if (range) {
        *range = VT100GridWindowedRangeFromAbsWindowedRange(absRange, overflow);
    }
    return match;
}

- (VT100GridCoordRange)rangeByTrimmingNullsFromRange:(VT100GridCoordRange)range
                                          trimSpaces:(BOOL)trimSpaces {
    VT100GridCoordRange result = range;
    int width = [_dataSource width];
    int lineY = result.start.y;
    const screen_char_t *line = [_dataSource screenCharArrayForLine:lineY].line;
    while (!VT100GridCoordEquals(result.start, range.end)) {
        if (lineY != result.start.y) {
            lineY = result.start.y;
            line = [_dataSource screenCharArrayForLine:lineY].line;
        }
        if (line[result.start.x].complexChar || line[result.start.x].image) {
            break;
        }
        unichar code = line[result.start.x].code;
        BOOL trim = ((code == 0) ||
                     code == DWL_SPACER ||
                     (trimSpaces && (code == ' ' || code == '\t' || code == TAB_FILLER)));
        if (trim) {
            result.start.x++;
            if (result.start.x == width) {
                result.start.x = 0;
                result.start.y++;
            }
        } else {
            break;
        }
    }

    while (!VT100GridCoordEquals(result.end, result.start)) {
        // x,y is the predecessor of result.end and is the cell to test.
        int x = result.end.x - 1;
        int y = result.end.y;
        if (x < 0) {
            x = width - 1;
            y = result.end.y - 1;
        }
        if (lineY != y) {
            lineY = y;
            line = [_dataSource screenCharArrayForLine:y].line;
        }
        if (line[x].complexChar || line[x].image) {
            break;
        }
        unichar code = line[x].code;
        BOOL trim = ((code == 0) ||
                     code == DWL_SPACER ||
                     (trimSpaces && (code == ' ' || code == '\t' || code == TAB_FILLER)));
        if (trim) {
            result.end = VT100GridCoordMake(x, y);
        } else {
            break;
        }
    }

    return result;
}

- (IBAction)revealContentNavigationShortcuts:(id)sender {
    [self convertVisibleSearchResultsToContentNavigationShortcutsWithAction:iTermContentNavigationActionOpen
                                                                 clearOnEnd:NO];
}

- (IBAction)selectAll:(id)sender {
    NSRange absRangeToSelect;

    if (_findOnPageHelper.absLineRange.length > 0 &&
        _findOnPageHelper.absLineRange.location != NSNotFound) {
        absRangeToSelect = _findOnPageHelper.absLineRange;
    } else {
        const long long overflow = _dataSource.totalScrollbackOverflow;
        absRangeToSelect = NSMakeRange(overflow, [_dataSource numberOfLines]);
    }
    // Set the selection region to the whole text.
    [_selection beginSelectionAtAbsCoord:VT100GridAbsCoordMake(0, absRangeToSelect.location)
                                    mode:kiTermSelectionModeCharacter
                                  resume:NO
                                  append:NO];
    [_selection moveSelectionEndpointTo:VT100GridAbsCoordMake([_dataSource width],
                                                              NSMaxRange(absRangeToSelect) - 1)];
    [_selection endLiveSelection];
    if ([iTermPreferences boolForKey:kPreferenceKeySelectionCopiesText]) {
        [self copySelectionAccordingToUserPreferences];
    }
}

- (IBAction)selectCurrentCommand:(id)sender {
    DLog(@"selectCurrentCommand");
    NSArray<iTermSubSelection *> *subs = [_delegate textViewSubSelectionsOfCurrentCommand];
    if (subs.count == 0) {
        return;
    }
    [_selection clearSelection];
    [_selection addSubSelections:subs];
    if ([iTermPreferences boolForKey:kPreferenceKeySelectionCopiesText]) {
        [self copySelectionAccordingToUserPreferences];
    }
}

- (IBAction)selectOutputOfLastCommand:(id)sender {
    DLog(@"selectOutputOfLastCommand:");
    [self selectRange:[_delegate textViewRangeOfLastCommandOutput]];
}

- (IBAction)nextWorkgroupPeer:(id)sender {
    [_delegate textViewActivateNextWorkgroupPeer];
}

- (IBAction)previousWorkgroupPeer:(id)sender {
    [_delegate textViewActivatePreviousWorkgroupPeer];
}

- (void)selectRange:(VT100GridAbsCoordRange)range {
    DLog(@"The range is %@", VT100GridAbsCoordRangeDescription(range));

    if (range.start.x < 0) {
        DLog(@"Aborting");
        return;
    }

    DLog(@"Total scrollback overflow is %lld", [_dataSource totalScrollbackOverflow]);

    // `range` is LOGICAL. Commit it as a logical selection rather than driving a
    // character-mode live selection, which with bidi on would treat these as
    // visual columns and mis-select on right-to-left lines.
    [_selection setSelectedLogicalRange:VT100GridAbsWindowedRangeMake(range, 0, 0)
                                   mode:kiTermSelectionModeCharacter];
    DLog(@"Done selecting output of last command.");

    if ([iTermPreferences boolForKey:kPreferenceKeySelectionCopiesText]) {
        [self copySelectionAccordingToUserPreferences];
    }
}

- (void)deselect {
    [_selection endLiveSelection];
    [_selection clearSelection];
}

- (NSString *)selectedText {
    return [self selectedTextInSelection:self.selection];
}

- (NSString *)selectedTextInSelection:(iTermSelection *)selection {
    if (selection == self.selection && _contextMenuHelper.savedSelectedText) {
        DLog(@"Returning saved selected text");
        return _contextMenuHelper.savedSelectedText;
    }
    return [self selectedTextCappedAtSize:0 inSelection:selection];
}

- (NSString *)selectedTextCappedAtSize:(int)maxBytes {
    return [self selectedTextCappedAtSize:0 inSelection:self.selection];
}

- (NSString *)selectedTextCappedAtSize:(int)maxBytes inSelection:(iTermSelection *)selection {
    return [self selectedTextWithStyle:iTermCopyTextStylePlainText
                          cappedAtSize:maxBytes
                     minimumLineNumber:0
                            timestamps:NO
                             selection:selection];
}

- (BOOL)_haveShortSelection {
    int width = [_dataSource width];
    return [_selection hasSelection] && [_selection length] <= MAX(80, width);
}

- (BOOL)haveReasonableSelection {
    return [_selection hasSelection] && [_selection length] <= 1000000;
}

- (iTermLogicalMovementHelper *)logicalMovementHelperForCursorCoordinate:(VT100GridCoord)relativeCursorCoord {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    VT100GridAbsCoord cursorCoord = VT100GridAbsCoordMake(relativeCursorCoord.x,
                                                          relativeCursorCoord.y + overflow);
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    iTermLogicalMovementHelper *helper =
    [[iTermLogicalMovementHelper alloc] initWithTextExtractor:extractor
                                                    selection:_selection
                                             cursorCoordinate:cursorCoord
                                                        width:[_dataSource width]
                                                numberOfLines:[_dataSource numberOfLines]
                                      totalScrollbackOverflow:overflow];
    helper.delegate = self.dataSource;
    return [helper autorelease];
}

- (void)moveSelectionEndpoint:(PTYTextViewSelectionEndpoint)endpoint
                  inDirection:(PTYTextViewSelectionExtensionDirection)direction
                           by:(PTYTextViewSelectionExtensionUnit)unit {
    return [self moveSelectionEndpoint:endpoint
                           inDirection:direction
                                    by:unit
                           cursorCoord:[self cursorCoord]];
}

- (void)moveSelectionEndpoint:(PTYTextViewSelectionEndpoint)endpoint
                  inDirection:(PTYTextViewSelectionExtensionDirection)direction
                           by:(PTYTextViewSelectionExtensionUnit)unit
                  cursorCoord:(VT100GridCoord)cursorCoord {
    iTermLogicalMovementHelper *helper = [self logicalMovementHelperForCursorCoordinate:cursorCoord];
    VT100GridAbsCoordRange newRange =
    [helper moveSelectionEndpoint:endpoint
                      inDirection:direction
                               by:unit];

    [self withRelativeCoordRange:newRange block:^(VT100GridCoordRange range) {
        [self scrollLineNumberRangeIntoView:VT100GridRangeMake(range.start.y,
                                                               range.end.y - range.start.y)];
    }];

    // Copy to pasteboard if needed.
    if ([iTermPreferences boolForKey:kPreferenceKeySelectionCopiesText]) {
        [self copySelectionAccordingToUserPreferences];
    }
}

- (BOOL)selectionScrollAllowed {
    return [self.delegate textViewSelectionScrollAllowed];
}

// Returns YES if the selection changed.
// The mouse reports the column it physically points at (visual). On a
// bidi-reordered line that differs from the logical cell the selection model
// stores, which is why a right-to-left selection used to highlight the wrong
// cells. Returns the input unchanged when bidi is off or the line has no
// reordering, so left-to-right text is untouched.
- (VT100GridCoord)logicalCoordForVisualCoord:(VT100GridCoord)visualCoord {
    if (![iTermPreferences bidiEnabled]) {
        return visualCoord;
    }
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    extractor.supportBidi = YES;
    return [extractor logicalCoordForVisualCoord:visualCoord];
}

- (VT100GridCoord)mouseReportCoordForVisualCoord:(VT100GridCoord)visualCoord {
    // This runs for every reported mouse event, including any-event motion, so
    // look up the line's bidi info directly instead of building an extractor
    // and copying the line.
    if (![iTermPreferences bidiEnabled]) {
        return visualCoord;
    }
    const int firstLiveLine = [_dataSource numberOfLines] - [_dataSource height];
    iTermBidiDisplayInfo *bidi = [_dataSource bidiInfoForLine:visualCoord.y + firstLiveLine];
    if (!bidi) {
        return visualCoord;
    }
    return VT100GridCoordMake([bidi logicalForVisual:visualCoord.x], visualCoord.y);
}

- (BOOL)moveSelectionEndpointToX:(int)x Y:(int)y locationInTextView:(NSPoint)locationInTextView {
    if (!_selection.live) {
        return NO;
    }

    DLog(@"Move selection endpoint to %d,%d, coord=%@",
         x, y, [NSValue valueWithPoint:locationInTextView]);
    int width = [_dataSource width];
    BOOL completingPreviousLine = NO;
    if (locationInTextView.y == 0) {
        x = y = 0;
    } else if (locationInTextView.x < [iTermPreferences sideMargins] && _selection.liveRange.coordRange.start.y < y) {
        // complete selection of previous line
        completingPreviousLine = YES;
        x = width;
        y--;
    }
    const int numberOfLines = [_dataSource numberOfLines];
    if (y >= numberOfLines) {
        y = numberOfLines - 1;
    }
    // The x above is a VISUAL coordinate. Character selections are VISUAL on
    // bidi lines: the live range stores the columns the user dragged over,
    // the highlight converts per line, and endLiveSelection decomposes into
    // logical subselections, so x passes through untouched. Word and line
    // modes expand from the logical cell, so convert for them; a no-op on
    // left-to-right lines. Only convert for an on-screen line: selection
    // auto-scroll can pass a y below the top (negative) or an empty buffer
    // can leave y = -1, and fetching that line to read its bidi info would
    // assert.
    // Convert unless the live range is VISUAL. A new character drag with bidi on
    // stores visual columns (liveRangeIsVisual == YES), so x passes through. But a
    // shift-click EXTEND of a character selection restored its range from a
    // committed LOGICAL subselection (liveRangeIsVisual == NO), so its moving
    // endpoint must be converted like word/line modes, or the anchor (logical) and
    // endpoint (visual) mix and select the mirror cells on a right-to-left line.
    // A character selection's endpoint is a boundary between cells, which converts differently
    // from a cell on a right-to-left run. The right edge of the row (x == width) is a boundary too:
    // on a right-justified row it is the start of the line.
    if (!completingPreviousLine && y >= 0 && y < numberOfLines &&
        !_selection.liveRangeIsVisual &&
        x >= 0) {
        if (_selection.selectionMode == kiTermSelectionModeCharacter) {
            if (x <= width) {
                x = [self logicalBoundaryForVisualBoundary:VT100GridCoordMake(x, y)].x;
            }
        } else {
            x = [self logicalCellForVisualCoord:VT100GridCoordMake(x, y)].x;
        }
    }
    const BOOL hasColumnWindow = (_selection.liveRange.columnWindow.location > 0 ||
                                  _selection.liveRange.columnWindow.length < width);
    if (hasColumnWindow &&
        !VT100GridRangeContains(_selection.liveRange.columnWindow, x)) {
        DLog(@"Mouse has wandered outside columnn window %@", VT100GridRangeDescription(_selection.liveRange.columnWindow));
        [_selection clearColumnWindowForLiveSelection];
    }
    const BOOL result = [_selection moveSelectionEndpointTo:VT100GridAbsCoordMake(x, y + _dataSource.totalScrollbackOverflow)];
    DLog(@"moveSelectionEndpoint. selection=%@", _selection);
    return result;
}

- (BOOL)growSelectionLeft {
    if (![_selection hasSelection]) {
        return NO;
    }

    [self moveSelectionEndpoint:kPTYTextViewSelectionEndpointStart
                    inDirection:kPTYTextViewSelectionExtensionDirectionLeft
                             by:kPTYTextViewSelectionExtensionUnitWord];

    return YES;
}

- (void)growSelectionRight {
    if (![_selection hasSelection]) {
        return;
    }

    [self moveSelectionEndpoint:kPTYTextViewSelectionEndpointEnd
                    inDirection:kPTYTextViewSelectionExtensionDirectionRight
                             by:kPTYTextViewSelectionExtensionUnitWord];
}

- (BOOL)isAnyCharSelected {
    return [_selection hasSelection];
}

- (NSString *)getWordForX:(int)x
                        y:(int)y
                    range:(VT100GridWindowedRange *)rangePtr
          respectDividers:(BOOL)respectDividers {
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    // The caller (word selection) passes a coordinate that has already been
    // converted from visual to logical. Run the extractor in logical space
    // (supportBidi off) so it neither re-converts the input (which would land on
    // the mirror-image cell) nor converts the result back to visual. That keeps
    // the returned word range logical, matching how the selection is stored,
    // highlighted, and copied.
    extractor.supportBidi = NO;
    VT100GridCoord coord = VT100GridCoordMake(x, y);
    if (respectDividers) {
        [extractor restrictToLogicalWindowIncludingCoord:coord];
    }
    VT100GridWindowedRange range = [extractor rangeForWordAt:coord  maximumLength:kLongMaximumWordLength];
    if (rangePtr) {
        *rangePtr = range;
    }

    return [extractor contentInRange:range
                   attributeProvider:nil
                          nullPolicy:kiTermTextExtractorNullPolicyTreatAsSpace
                                 pad:YES
                  includeLastNewline:NO
              trimTrailingWhitespace:NO
                        cappedAtSize:-1
                        truncateTail:YES
                   continuationChars:nil
                              coords:nil
                   deduplicateDECDHL:NO];
}

- (BOOL)liveSelectionRespectsSoftBoundaries {
    if (_selection.haveClearedColumnWindow) {
        return NO;
    }
    return [[iTermController sharedInstance] selectionRespectsSoftBoundaries];
}

#pragma mark - Copy/Paste

- (void)copySelectionAccordingToUserPreferences {
    DLog(@"copySelectionAccordingToUserPreferences");
    if ([iTermAdvancedSettingsModel copyWithStylesByDefault]) {
        [self copyWithStyles:self];
    } else {
        [self copy:self];
    }
}

- (BOOL)canCopy {
    return [_selection hasSelection] || [self anyPortholeHasSelection] || [self.delegate textViewSelectedCommandMark] != nil;
}

- (void)copy:(id)sender {
    if ([self anyPortholeHasSelection]) {
        [self copyFromPortholeAsPlainText];
        return;
    }
    if (!_selection.hasSelection && [self.delegate textViewSelectedCommandMark] != nil) {
        [self copySelectedCommand];
        return;
    }
    [self copySelection:self.selection];
}

- (void)copySelection:(iTermSelection *)selection {
    DLog(@"-[PTYTextView copy:] called");
    DLog(@"%@", [NSThread callStackSymbols]);

    if ([self selectionIsBig:selection]) {
        [self asynchronouslyVendSelectedTextWithStyle:iTermCopyTextStylePlainText
                                         cappedAtSize:INT_MAX
                                    minimumLineNumber:0
                                            selection:selection];
        return;
    }

    NSString *copyString = [self selectedTextInSelection:selection];
    [self copyString:copyString];

    __weak __typeof(self) weakSelf = self;
    [iTermJSONPrettyPrinter promoteIfJSONWithString:copyString
                                           callback:^BOOL{
        return [weakSelf.delegate textViewShowJSONPromotion];
    }];
}

- (BOOL)copyString:(NSString *)copyString {
    if ([iTermAdvancedSettingsModel disallowCopyEmptyString] && copyString.length == 0) {
        DLog(@"Disallow copying empty string");
        return NO;
    }
    DLog(@"Will copy this string: “%@”. selection=%@", copyString, _selection);
    if (copyString) {
        NSPasteboard *pboard = [NSPasteboard generalPasteboard];
        [pboard declareTypes:@[ NSPasteboardTypeString ] owner:self];
        [pboard setString:copyString forType:NSPasteboardTypeString];
    }

    [[PasteboardHistory sharedInstance] save:copyString];
    return YES;
}

- (BOOL)copyData:(NSData *)data {
    NSString *maybeString = [data stringWithEncoding:NSUTF8StringEncoding];
    if (maybeString) {
        return [self copyString:maybeString];
    }
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setData:data forType:@"public.data"];
    return YES;
}

- (IBAction)copyWithStyles:(id)sender {
    if ([self anyPortholeHasSelection]) {
        [self copyFromPortholeAsAttributedString];
        return;
    }
    if (!_selection.hasSelection && [self.delegate textViewSelectedCommandMark] != nil) {
        [self copySelectedCommandWithStyles];
        return;
    }
    [self copySelectionWithStyles:self.selection];
}

- (void)copySelectionWithStyles:(iTermSelection *)selection {
    if ([self selectionIsBig:selection]) {
        [self asynchronouslyVendSelectedTextWithStyle:iTermCopyTextStyleAttributed
                                         cappedAtSize:INT_MAX
                                    minimumLineNumber:0
                                            selection:selection];
        return;
    }

    NSPasteboard *pboard = [NSPasteboard generalPasteboard];

    DLog(@"-[PTYTextView copyWithStyles:] called");
    NSAttributedString *copyAttributedString = [self selectedAttributedTextWithPad:NO
                                                                         selection:selection];
    if ([iTermAdvancedSettingsModel disallowCopyEmptyString] &&
        copyAttributedString.length == 0) {
        DLog(@"Disallow copying empty string");
        return;
    }

    DLog(@"Have selected text of length %d. selection=%@", (int)[copyAttributedString length], selection);
    NSMutableArray *types = [NSMutableArray array];
    if (copyAttributedString) {
        [types addObject:NSPasteboardTypeRTF];
    }
    [pboard declareTypes:types owner:self];
    if (copyAttributedString) {
        // I used to convert this to RTF data using
        // RTFFromRange:documentAttributes: but images wouldn't paste right.
        [pboard clearContents];
        [pboard writeObjects:@[ copyAttributedString ]];
    }
    // I used to do
    //   [pboard setString:[copyAttributedString string] forType:NSPasteboardTypeString]
    // but this seems to take precedence over the attributed version for
    // pasting sometimes, for example in TextEdit.
    [[PasteboardHistory sharedInstance] save:[copyAttributedString string]];
}

- (IBAction)copyWithControlSequences:(id)sender {
    if ([self anyPortholeHasSelection]) {
        [self copyFromPortholeWithControlSequences];
        return;
    }
    if (!_selection.hasSelection && [self.delegate textViewSelectedCommandMark] != nil) {
        [self copySelectedCommandWithControlSequences];
        return;
    }
    [self copySelectionWithControlSequences:_selection];
}

- (void)copySelectionWithControlSequences:(iTermSelection *)selection {
    DLog(@"-[PTYTextView copyWithControlSequences:] called");
    DLog(@"%@", [NSThread callStackSymbols]);

    if ([self selectionIsBig:selection]) {
        [self asynchronouslyVendSelectedTextWithStyle:iTermCopyTextStyleWithControlSequences
                                         cappedAtSize:INT_MAX
                                    minimumLineNumber:0
                                            selection:selection];
        return;
    }

    NSString *copyString = [self selectedTextWithStyle:iTermCopyTextStyleWithControlSequences
                                          cappedAtSize:-1
                                     minimumLineNumber:0
                                            timestamps:NO
                                             selection:selection];

    if ([iTermAdvancedSettingsModel disallowCopyEmptyString] && copyString.length == 0) {
        DLog(@"Disallow copying empty string");
        return;
    }
    DLog(@"Have selected text: “%@”. selection=%@", copyString, _selection);
    if (copyString) {
        NSPasteboard *pboard = [NSPasteboard generalPasteboard];
        [pboard declareTypes:[NSArray arrayWithObject:NSPasteboardTypeString] owner:self];
        [pboard setString:copyString forType:NSPasteboardTypeString];
    }

    [[PasteboardHistory sharedInstance] save:copyString];
}

- (void)paste:(id)sender {
    DLog(@"Checking if delegate %@ can paste", _delegate);
    if ([_delegate respondsToSelector:@selector(paste:)]) {
        DLog(@"Calling paste on delegate.");
        [_delegate paste:sender];
        if (!_selection.live && [iTermAdvancedSettingsModel pastingClearsSelection]) {
            [self deselect];
        }
    }
}

- (void)pasteOptions:(id)sender {
    [_delegate pasteOptions:sender];
}

- (void)pasteSelection:(id)sender {
    [_delegate textViewPasteFromSessionWithMostRecentSelection:[sender tag]];
}

- (IBAction)pasteBase64Encoded:(id)sender {
    NSData *data = [[NSPasteboard generalPasteboard] dataForFirstFile];
    if (data) {
        [_delegate pasteString:[data stringWithBase64EncodingWithLineBreak:@"\r"]];
    }
}

- (BOOL)pasteValuesOnPasteboard:(NSPasteboard *)pasteboard cdToDirectory:(BOOL)cdToDirectory {
    // Paste string or filenames in.
    NSArray *types = [pasteboard types];

    if ([types containsObject:NSPasteboardTypeFileURL]) {
        // Filenames were dragged.
        NSArray *filenames = [pasteboard filenamesOnPasteboardWithShellEscaping:YES forPaste:YES];
        if (filenames.count) {
            BOOL pasteNewline = NO;

            NSMutableString *stringToPaste = [NSMutableString string];
            if (cdToDirectory) {
                // cmd-drag: "cd" to dragged directory (well, we assume it's a directory).
                // If multiple files are dragged, balk.
                if (filenames.count > 1) {
                    return NO;
                } else {
                    [stringToPaste appendString:@"cd "];
                    filenames = [filenames mapWithBlock:^NSString *(NSString *filename) {
                        if ([[NSFileManager defaultManager] itemIsDirectory:[filename stringByResolvingSymlinksInPath]]) {
                            return filename;
                        }
                        return [filename stringByDeletingLastPathComponent];
                    }];
                    pasteNewline = YES;
                }
            }

            if (filenames.count >= 1 && [_delegate textViewPasteFiles:filenames]) {
                return YES;
            }
            // Paste filenames separated by spaces.
            [stringToPaste appendString:[filenames componentsJoinedByString:@" "]];
            if (pasteNewline) {
                // For cmd-drag, we append a newline.
                [stringToPaste appendString:@"\r"];
                [_delegate pasteStringWithoutBracketing:stringToPaste];
            } else if (!cdToDirectory) {
                [stringToPaste appendString:@" "];
                [_delegate pasteString:stringToPaste];
            }

            return YES;
        }
    }

    if ([types containsObject:NSPasteboardTypeString]) {
        NSString *string = [pasteboard stringForType:NSPasteboardTypeString];
        if (string.length) {
            [_delegate pasteString:string];
            return YES;
        }
    }

    return NO;
}

#pragma mark - Content

- (NSAttributedString *)attributedContent {
    return [self contentWithAttributes:YES timestamps:NO];
}

- (NSString *)content {
    return [self contentWithAttributes:NO timestamps:NO];
}

- (NSDictionary *(^)(screen_char_t, iTermExternalAttribute *, const iTermImmutableMetadata *))attributeProviderUsingProcessedColors:(BOOL)processed
                                                                        elideDefaultBackgroundColor:(BOOL)elideDefaultBackgroundColor {
    return [[^NSDictionary *(screen_char_t theChar, iTermExternalAttribute *ea, const iTermImmutableMetadata *metadata) {
        return [self charAttributes:theChar externalAttributes:ea metadata:metadata processed:processed elideDefaultBackgroundColor:elideDefaultBackgroundColor];
    } copy] autorelease];
}

- (id)contentWithAttributes:(BOOL)attributes timestamps:(BOOL)timestamps {
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    extractor.addTimestamps = timestamps;
    VT100GridCoordRange theRange = VT100GridCoordRangeMake(0,
                                                           0,
                                                           [_dataSource width],
                                                           [_dataSource numberOfLines] - 1);
    NSDictionary *(^attributeProvider)(screen_char_t, iTermExternalAttribute *, const iTermImmutableMetadata *) = nil;
    if (attributes) {
        attributeProvider = [self attributeProviderUsingProcessedColors:NO elideDefaultBackgroundColor:NO];
    }
    return [extractor contentInRange:VT100GridWindowedRangeMake(theRange, 0, 0)
                   attributeProvider:attributeProvider
                          nullPolicy:kiTermTextExtractorNullPolicyTreatAsSpace
                                 pad:NO
                  includeLastNewline:YES
              trimTrailingWhitespace:NO
                        cappedAtSize:-1
                        truncateTail:YES
                   continuationChars:nil
                              coords:nil
                   deduplicateDECDHL:YES];
}

// Save method
- (void)saveDocumentAs:(id)sender {
    iTermModernSavePanel *aSavePanel = [[[iTermModernSavePanel alloc] init] autorelease];
    aSavePanel.preferredSSHIdentity = SSHIdentity.localhost;

    NSButton *timestampsButton = [[[NSButton alloc] init] autorelease];
    [timestampsButton setButtonType:NSButtonTypeSwitch];
    timestampsButton.title = NSLocalizedStringWithDefaultValue(@"PTYTextView.IncludeTimestamps", nil, [NSBundle mainBundle], @"Include timestamps", @"Save panel checkbox to include timestamps in the saved log");
    NSString *userDefaultsKey = @"NoSyncSaveWithTimestamps";
    timestampsButton.state = [[iTermUserDefaults userDefaults] boolForKey:userDefaultsKey] ? NSControlStateValueOn : NSControlStateValueOff;
    [timestampsButton sizeToFit];
    [aSavePanel setAccessoryView:timestampsButton];

    NSString *path = @"";
    NSArray *searchPaths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                               NSUserDomainMask,
                                                               YES);
    if ([searchPaths count]) {
        path = [searchPaths objectAtIndex:0];
    }

    NSDateFormatter *dateFormatter = [[[NSDateFormatter alloc] init] autorelease];
    dateFormatter.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"yyyy-MM-dd hh-mm-ss" options:0 locale:nil];
    NSString *formattedDate = [dateFormatter stringFromDate:[NSDate date]];
    // Stupid mac os can't have colons in filenames
    formattedDate = [formattedDate stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    NSString *nowStr = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PTYTextView.LogFilename", nil, [NSBundle mainBundle], @"Log at %@.txt", @"Default filename for a saved log; %@ is the formatted date"), formattedDate];

    // Show the save panel. The first time it's done set the path, and from then on the save panel
    // will remember the last path you used.tmp
    [NSSavePanel setDirectoryURL:[NSURL fileURLWithPath:path] onceForID:@"saveDocumentAs:" savePanel:aSavePanel];
    aSavePanel.nameFieldStringValue = nowStr;
    __weak __typeof(aSavePanel) weakSavePanel = aSavePanel;
    [aSavePanel beginWithFallbackWindow:self.window handler:^(NSModalResponse result, iTermSavePanelItem *item) {
        __strong __typeof(weakSavePanel) savePanel = weakSavePanel;
        if (!savePanel) {
            return;
        }
        if (result != NSModalResponseOK) {
            return;
        }
        const BOOL wantTimestamps = timestampsButton.state == NSControlStateValueOn;
        [[iTermUserDefaults userDefaults] setBool:wantTimestamps forKey:userDefaultsKey];
        [[self dataToSaveWithTimestamps:wantTimestamps] writeToSaveItem:item completionHandler:^(NSError *error) {
            if (error) {
                DLog(@"Beep: can't write to %@", item);
                NSBeep();
            }
        }];
    }];
}

- (NSData *)dataToSaveWithTimestamps:(BOOL)timestamps {
    if (!timestamps) {
        NSString *string = [self selectedText];
        if (!string) {
            string = [self content];
        }

        return [string dataUsingEncoding:[_delegate textViewEncoding]
                     allowLossyConversion:YES];
    }

    return [[self selectedTextWithStyle:iTermCopyTextStylePlainText
                           cappedAtSize:0
                      minimumLineNumber:0
                             timestamps:YES
                              selection:self.selection] dataUsingEncoding:[_delegate textViewEncoding]
            allowLossyConversion:YES];
}

#pragma mark - Miscellaneous Actions

- (IBAction)terminalStateSetEmulationLevel:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalStateToggleLiteralMode:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalStateToggleAlternateScreen:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleFocusReporting:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleMouseReporting:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateTogglePasteBracketing:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleApplicationCursor:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleApplicationKeypad:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalToggleKeyboardMode:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalStateReset:(id)sender {
    [self.delegate textViewResetTerminal];
}

- (IBAction)movePane:(id)sender {
    [_delegate textViewMovePane];
}

- (IBAction)bury:(id)sender {
    [_delegate textViewBurySession];
}

#pragma mark - Marks

- (void)beginFlash:(NSString *)flashIdentifier {
    if ([flashIdentifier isEqualToString:kiTermIndicatorBell] &&
        [iTermAdvancedSettingsModel traditionalVisualBell]) {
        [_indicatorsHelper beginFlashingFullScreen];
    } else {
        NSColor *backgroundColor = [_colorMap colorForKey:kColorMapBackground];
        const BOOL isDark = [backgroundColor isDark];
        [_indicatorsHelper beginFlashingIndicator:flashIdentifier darkBackground:isDark];
    }
}

- (void)highlightMarkOnLine:(int)line hasErrorCode:(BOOL)hasErrorCode {
    const CGFloat y = line * _lineHeight + NSMinY(self.frame);
    NSView *highlightingView = [[[iTermHighlightRowView alloc] initWithFrame:NSMakeRect(0, y, self.frame.size.width, _lineHeight)] autorelease];
    [highlightingView setWantsLayer:YES];
    [self.enclosingScrollView.documentView addSubview:highlightingView];

    // Set up layer's initial state
    highlightingView.layer.backgroundColor = hasErrorCode ? [[NSColor redColor] CGColor] : [[NSColor blueColor] CGColor];
    highlightingView.layer.opaque = NO;
    highlightingView.layer.opacity = 0.75;

    // Animate it out, removing from superview when complete.
    [CATransaction begin];
    [highlightingView retain];
    [CATransaction setCompletionBlock:^{
        [highlightingView removeFromSuperview];
        [highlightingView release];
    }];
    const NSTimeInterval duration = PTYTextViewHighlightLineAnimationDuration;

    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"opacity"];
    animation.fromValue = (id)@0.75;
    animation.toValue = (id)@0.0;
    animation.duration = duration;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    animation.removedOnCompletion = NO;
    animation.fillMode = kCAFillModeForwards;
    [highlightingView.layer addAnimation:animation forKey:@"opacity"];

    [CATransaction commit];

    if (!_highlightedRows) {
        _highlightedRows = [[NSMutableArray alloc] init];
    }

    iTermHighlightedRow *entry = [[iTermHighlightedRow alloc] initWithAbsoluteLineNumber:_dataSource.totalScrollbackOverflow + line
                                                                                 success:!hasErrorCode];
    [_highlightedRows addObject:entry];
    [_delegate textViewDidHighlightMark];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self removeHighlightedRow:entry];
        [entry release];
    });
}

- (void)removeHighlightedRow:(iTermHighlightedRow *)row {
    [_highlightedRows removeObject:row];
}

#pragma mark - Annotations

- (void)addViewForNote:(id<PTYAnnotationReading>)annotation focus:(BOOL)focus visible:(BOOL)visible {
    PTYNoteViewController *note = [[[PTYNoteViewController alloc] initWithAnnotation:annotation] autorelease];
    note.delegate = self;
    [_notes addObject:note];
    // Make sure scrollback overflow is reset.
    if (note.annotation.stringValue.length) {
        [note sizeToFit];
    }
    [self refresh];
    [note.view removeFromSuperview];
    [self addSubview:note.view];
    [self updateNoteViewFrames];
    [note setNoteHidden:!visible];
    if (visible) {
        [self requestDelegateRedraw];
        if (focus) {
            [note makeFirstResponder];
        }
        [self updateAlphaValue];
    }
}

- (void)addNote {
    if (![_selection hasSelection]) {
        return;
    }
    [self withRelativeCoordRange:_selection.lastAbsRange.coordRange block:^(VT100GridCoordRange range) {
        PTYAnnotation *annotation = [[[PTYAnnotation alloc] init] autorelease];
        [_dataSource addNote:annotation inRange:range focus:YES visible:YES];
    }];
}

- (void)showNotes:(id)sender {
}

- (void)updateNoteViewFrames {
    for (PTYNoteViewController *note in _notes) {
        VT100GridCoordRange coordRange = [_dataSource coordRangeOfAnnotation:note.annotation];
        if (coordRange.end.y >= 0) {
            // The left edge of the column after the note, which follows a row laid out at
            // natural width.
            const NSRect endRect = [self rectForCoord:coordRange.end];
            [note setAnchor:NSMakePoint(NSMinX(endRect), (1 + coordRange.end.y) * _lineHeight)];
        }
    }
}

// Each annotation in the session has a PTYNoteView among this view's subviews, hidden or not.
- (BOOL)hasAnyAnnotations {
    for (NSView *view in [self subviews]) {
        if ([view isKindOfClass:[PTYNoteView class]]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)anyAnnotationsAreVisible {
    for (NSView *view in [self subviews]) {
        if ([view isKindOfClass:[PTYNoteView class]]) {
            if (!view.hidden) {
                return YES;
            }
        }
    }
    return NO;
}

- (void)showHideNotes:(id)sender {
    [_delegate textViewToggleAnnotations];
}

#pragma mark - Cursor

- (void)updateCursor:(NSEvent *)event {
    [self updateCursorAndUnderlinedRange:event];
}

- (void)kittyDragDidBegin {
    [_mouseHandler kittyDragDidBegin];
}

- (VT100GridCoord)moveCursorHorizontallyTo:(VT100GridCoord)target from:(VT100GridCoord)cursor {
    DLog(@"Moving cursor horizontally from %@ to %@",
         VT100GridCoordDescription(cursor), VT100GridCoordDescription(target));
    VT100Output *terminalOutput = [_dataSource terminalOutput];
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    // Snap target off DWL_SPACER/DWC_RIGHT — cursor should never land on either.
    if ([extractor haveDoubleWidthExtensionAt:target]) {
        target = [extractor predecessorOfCoord:VT100GridCoordMake(target.x + 1, target.y)];
    }
    NSComparisonResult initialOrder = VT100GridCoordOrder(cursor, target);
    // Note that we could overshoot the destination because of double-width characters if the target
    // is a DWC_RIGHT or DWL_SPACER.
    NSMutableString *stringToSend = [NSMutableString string];
    NSString *rightArrow = [[terminalOutput keyArrowRight:0] stringWithEncoding:NSISOLatin1StringEncoding];
    NSString *leftArrow = [[terminalOutput keyArrowLeft:0] stringWithEncoding:NSISOLatin1StringEncoding];
    while (![extractor coord:cursor isEqualToCoord:target]) {
        DLog(@"Cursor is at %@, want it to go to %@", VT100GridCoordDescription(cursor),
             VT100GridCoordDescription(target));
        const VT100GridCoord before = cursor;
        switch (initialOrder) {
            case NSOrderedAscending:
                [stringToSend appendString:rightArrow];
                cursor = [extractor successorOfCoord:cursor];
                break;

            case NSOrderedDescending:
                [stringToSend appendString:leftArrow];
                cursor = [extractor predecessorOfCoord:cursor];
                break;

            case NSOrderedSame:
                break;
        }
        if (VT100GridCoordEquals(before, cursor)) {
            DLog(@"Cursor did not move. Aborting");
            break;
        }
    }
    [_delegate writeStringWithLatin1Encoding:stringToSend];

    DLog(@"Cursor did move horizontally to %@", VT100GridCoordDescription(cursor));
    return cursor;
}

- (void)placeCursorOnCurrentLineWithEvent:(NSEvent *)event
                               verticalOk:(BOOL)verticalOk {
    DLog(@"PTYTextView placeCursorOnCurrentLineWithEvent BEGIN %@", event);

    NSPoint clickPoint = [self clickPoint:event allowRightMarginOverflow:NO];
    // The cursor walks through logical cells, so aim at the logical cell drawn under the mouse.
    VT100GridCoord target = [self logicalCoordForVisualCoord:VT100GridCoordMake(clickPoint.x, clickPoint.y)];
    VT100Output *terminalOutput = [_dataSource terminalOutput];

    VT100GridCoord cursor = VT100GridCoordMake([_dataSource cursorX] - 1,
                                               [_dataSource absoluteLineNumberOfCursor] - [_dataSource totalScrollbackOverflow]);
    if (!verticalOk) {
        DLog(@"Vertical movement not allowed");
        [self moveCursorHorizontallyTo:target from:cursor];
        return;
    }

    if (cursor.x > target.x) {
        DLog(@"Move cursor left before any vertical movement");
        // current position is right of target x,
        // so first move to left, and (if necessary)
        // up or down afterwards
        cursor = [self moveCursorHorizontallyTo:VT100GridCoordMake(target.x, cursor.y)
                                           from:cursor];
    }

    // Move cursor vertically.
    DLog(@"Move cursor vertically from %@ to y=%d", VT100GridCoordDescription(cursor), target.y);
    while (cursor.y != target.y) {
        if (cursor.y > target.y) {
            [_delegate writeStringWithLatin1Encoding:[[terminalOutput keyArrowUp:0] stringWithEncoding:NSISOLatin1StringEncoding]];
            cursor.y--;
        } else {
            [_delegate writeStringWithLatin1Encoding:[[terminalOutput keyArrowDown:0] stringWithEncoding:NSISOLatin1StringEncoding]];
            cursor.y++;
        }
    }

    if (cursor.x != target.x) {
        [self moveCursorHorizontallyTo:target from:cursor];
    }

    DLog(@"PTYTextView placeCursorOnCurrentLineWithEvent END");
}

- (VT100GridCoord)cursorCoord {
    return VT100GridCoordMake(_dataSource.cursorX - 1,
                              _dataSource.numberOfScrollbackLines + _dataSource.cursorY - 1);
}

#pragma mark - Badge

- (void)setBadgeLabel:(NSString *)badgeLabel {
    _badgeLabel.stringValue = badgeLabel;
    [self recomputeBadgeLabel];
}

- (void)recomputeBadgeLabel {
    if (!_delegate) {
        return;
    }

    _badgeLabel.fillColor = [_delegate textViewBadgeColor];
    _badgeLabel.backgroundColor = [_colorMap colorForKey:kColorMapBackground];
    _badgeLabel.viewSize = self.enclosingScrollView.documentVisibleRect.size;
    if (_badgeLabel.isDirty) {
        _badgeLabel.dirty = NO;
        _drawingHelper.badgeImage = [_badgeLabel image];
        [self requestDelegateRedraw];
    }
}

#pragma mark - Semantic History

- (void)setSemanticHistoryPrefs:(NSDictionary *)prefs {
    self.semanticHistoryController.prefs = prefs;
}

- (void)openSemanticHistoryPath:(NSString *)path
                  orRawFilename:(NSString *)rawFileName
                       fragment:(NSString *)fragment
                         target:(NSString *)target
               workingDirectory:(NSString *)workingDirectory
                     lineNumber:(NSString *)lineNumber
                   columnNumber:(NSString *)columnNumber
                         prefix:(NSString *)prefix
                         suffix:(NSString *)suffix
                     completion:(void (^)(BOOL))completion {
    [_urlActionHelper openSemanticHistoryPath:path
                                orRawFilename:rawFileName
                                     fragment:fragment
                                       target:target
                             workingDirectory:workingDirectory
                                   lineNumber:lineNumber
                                 columnNumber:columnNumber
                                       prefix:prefix
                                       suffix:suffix
                                   completion:completion];
}

- (BOOL)showCommandInfoForEvent:(NSEvent *)event {
    if (event.buttonNumber == 1) {
        iTermOffscreenCommandLine *offscreenCommandLine = [self offscreenCommandLineForClickAt:event.locationInWindow];
        if (offscreenCommandLine) {
            [self presentCommandInfoForOffscreenCommandLine:offscreenCommandLine event:event fromOffscreenCommandLine:YES];
            return YES;
        }
    }
    id<VT100ScreenMarkReading> mark = [_contextMenuHelper markForClick:event requireMargin:event.buttonNumber == 1];
    return [self showCommandInfoForMark:mark at:event.locationInWindow];
}

- (BOOL)showCommandInfoForMark:(id<VT100ScreenMarkReading>)mark at:(NSPoint)locationInWindow {
    if (mark.startDate != nil) {
        const VT100GridCoord coord = [self coordForPointInWindow:locationInWindow];
        const long long overflow = [self.dataSource totalScrollbackOverflow];
        NSDate *date = [self.dataSource timestampForLine:coord.y];
        [self presentCommandInfoForMark:mark
                     absoluteLineNumber:VT100GridAbsCoordFromCoord(coord, overflow).y
                                   date:date
                                  point:locationInWindow
               fromOffscreenCommandLine:NO];
        return YES;
    }
    return NO;
}

- (NSMenu *)titleBarMenu {
    return [_contextMenuHelper titleBarMenu];
}

#pragma mark - Drag and Drop

//
// Called when our drop area is entered
//
// The session's Kitty drag-and-drop bridge to route this drag to, or nil to use
// the default (paste/upload) behavior. A program must have announced it accepts
// drops, and Option must not be held (Option forces the default behavior).
- (iTermKittyDnDBridge *)kittyDnDBridgeForDrag {
    if ([NSEvent modifierFlags] & NSEventModifierFlagOption) {
        return nil;
    }
    iTermKittyDnDBridge *bridge = [self.delegate textViewKittyDnDBridge];
    return bridge.isAcceptingDrops ? bridge : nil;
}

// The bridge to route the current drag to, honoring the decision LATCHED at
// draggingEntered rather than re-deciding (which would let a mid-drag Option
// press or accept-toggle flip routing). nil means the legacy path owns this drag.
- (iTermKittyDnDBridge *)latchedKittyDragBridge {
    if (!_kittyDragRoutedForCurrentDrag) {
        return nil;
    }
    return [self.delegate textViewKittyDnDBridge];
}

// Computes the drop location for a drag: the screen-relative cell (0..height-1,
// matching iTerm2's mouse reporting, not the whole-buffer coordForPoint:) and the
// pointer's pixel position relative to the top-left of the grid. The spec says
// "Pixel x-coordinate origin is 0, 0 at top left of screen" and kitty sends the
// pointer's position there, NOT the offset within the cell.
- (void)kittyDnDCoord:(VT100GridCoord *)coordOut
                pixel:(NSPoint *)pixelOut
    forLocationInView:(NSPoint)locationInView {
    const NSRect liveRect = [self liveRect];
    const CGFloat relativeX = MAX(0, locationInView.x - liveRect.origin.x);
    const CGFloat relativeY = MAX(0, locationInView.y - liveRect.origin.y);
    // The same conversion as mouse reporting, so it follows a row laid out at natural width.
    VT100GridCoord coord = [self mouseHandlerCoordForPointInView:NSMakePoint(liveRect.origin.x + relativeX,
                                                                             liveRect.origin.y + relativeY)];
    // Clamp the cell to the visible grid so a drop in the right/bottom margin does
    // not report an out-of-range cell (x == width is not a valid cell). Use the
    // authoritative integer grid dimensions, not liveRect/_charWidth, which can
    // round a last-column drop one cell short for a non-integer cell width.
    const int maxX = MAX(0, [_dataSource width] - 1);
    const int maxY = MAX(0, [_dataSource height] - 1);
    coord.x = MIN(MAX(0, coord.x), maxX);
    coord.y = MIN(MAX(0, coord.y), maxY);
    *coordOut = coord;
    // Pointer pixel position relative to the grid origin (not a within-cell offset).
    *pixelOut = NSMakePoint(relativeX, relativeY);
}

- (void)kittyDnDParamsForSender:(id<NSDraggingInfo>)sender
                          coord:(VT100GridCoord *)coordOut
                          pixel:(NSPoint *)pixelOut
                      operation:(int *)operationOut {
    [self kittyDnDCoord:coordOut
                  pixel:pixelOut
      forLocationInView:[self convertPoint:sender.draggingLocation fromView:nil]];
    const NSDragOperation mask = [sender draggingSourceOperationMask];
    int operation = 0;
    if (mask & NSDragOperationCopy) {
        operation |= 1;
    }
    if (mask & NSDragOperationMove) {
        operation |= 2;
    }
    *operationOut = operation == 0 ? 1 : operation;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    // Latch the routing decision for this entry so mid-drag Option/accept changes
    // cannot flip it. (draggingUpdated: deliberately does NOT call this method, so
    // the latch is decided once per entry; it reuses latchedKittyDragBridge and
    // legacyDraggingOperationForSender: instead.)
    iTermKittyDnDBridge *bridge = [self kittyDnDBridgeForDrag];
    _kittyDragRoutedForCurrentDrag = (bridge != nil);
    if (bridge) {
        VT100GridCoord coord;
        NSPoint pixel;
        int operation;
        [self kittyDnDParamsForSender:sender coord:&coord pixel:&pixel operation:&operation];
        [bridge draggingEnteredWithCellX:coord.x
                                   cellY:coord.y
                                  pixelX:(int)round(pixel.x)
                                  pixelY:(int)round(pixel.y)
                               operation:operation
                              pasteboard:sender.draggingPasteboard];
        // Report the operation the bridge advertises: the program's accepted op
        // once it replies (t=m:o), or an optimistic offered op before then (so a
        // fast drop is not sprung back). See KittyDnDController.osDragOperation.
        DLog(@"draggingEntered: routed to Kitty DnD; forwardedDragOperation=%@ liveRect=%@ location=%@",
             @(bridge.forwardedDragOperation), NSStringFromRect([self liveRect]),
             NSStringFromPoint([self convertPoint:sender.draggingLocation fromView:nil]));
        return bridge.forwardedDragOperation;
    }
    return [self legacyDraggingOperationForSender:sender];
}

// The default (paste/upload) drag feedback, factored out so draggingUpdated: can
// reuse it WITHOUT calling draggingEntered: (which would re-latch the kitty/legacy
// routing decision on every update).
- (NSDragOperation)legacyDraggingOperationForSender:(id<NSDraggingInfo>)sender {
    int numValid = -1;
    NSDragOperation operation = [self dragOperationForSender:sender numberOfValidItems:&numValid];
    // Option-drag to copy: show drop targets only when there is actually a valid
    // drop. The view registers image pasteboard types for Kitty DnD, so without
    // this gate an image-only drag with no accepting program (e.g. an image from a
    // browser) would light up drop-target affordances for a drop that cannot land.
    if (([NSEvent modifierFlags] & NSEventModifierFlagOption) && numValid > 0) {
        _drawingHelper.showDropTargets = YES;
        [self.delegate textViewDidUpdateDropTargetVisibility];
    }
    if (numValid != sender.numberOfValidItemsForDrop) {
        sender.numberOfValidItemsForDrop = numValid;
    }
    [self requestDelegateRedraw];
    return operation;
}

- (void)draggingExited:(nullable id <NSDraggingInfo>)sender {
    // Report the leave to the program if this drag was routed to it, using the
    // latched decision so a mid-drag Option press does not suppress it (the
    // controller still no-ops the leave if the program has since sent t=A). The
    // drag left our view; clear the latch (a re-enter re-decides).
    [[self latchedKittyDragBridge] draggingExited];
    _kittyDragRoutedForCurrentDrag = NO;
    _drawingHelper.showDropTargets = NO;
    [self.delegate textViewDidUpdateDropTargetVisibility];
    [self requestDelegateRedraw];
}

// Called when the drag session ends over this destination. If the drag was routed
// to a Kitty DnD program but the program never accepted it (so performDragOperation:
// and draggingExited: did not fire and clear the latch), tell the program the drag
// left, so it does not stay stuck believing a drag is still hovering.
- (void)draggingEnded:(id<NSDraggingInfo>)sender {
    if (_kittyDragRoutedForCurrentDrag) {
        [[self latchedKittyDragBridge] draggingExited];
        _kittyDragRoutedForCurrentDrag = NO;
    }
}

//
// Called when the dragged object is moved within our drop area
//
- (NSDragOperation)draggingUpdated:(id <NSDraggingInfo>)sender {
    iTermKittyDnDBridge *bridge = [self latchedKittyDragBridge];
    if (bridge) {
        VT100GridCoord coord;
        NSPoint pixel;
        int operation;
        [self kittyDnDParamsForSender:sender coord:&coord pixel:&pixel operation:&operation];
        [bridge draggingUpdatedWithCellX:coord.x
                                   cellY:coord.y
                                  pixelX:(int)round(pixel.x)
                                  pixelY:(int)round(pixel.y)
                               operation:operation];
        // Option escape hatch: while Option is held, advertise the LEGACY operation
        // (the routing latch stays, so the program still gets hover updates) so the
        // OS calls performDragOperation: on release, where the Option branch falls
        // through to the paste/upload path. Without this, a program that rejected
        // the drop (forwardedDragOperation == none) makes the drag spring back and
        // performDragOperation: never fires, so "hold Option while dropping" cannot
        // engage. Matches the drop-time branch in performDragOperation:.
        if ([NSEvent modifierFlags] & NSEventModifierFlagOption) {
            return [self legacyDraggingOperationForSender:sender];
        }
        // Option was released after having been held: clear any legacy drop-target
        // affordance the Option branch drew, since releasing now routes to the
        // program, not a legacy paste.
        if (_drawingHelper.showDropTargets) {
            _drawingHelper.showDropTargets = NO;
            [self.delegate textViewDidUpdateDropTargetVisibility];
            [self requestDelegateRedraw];
        }
        DLog(@"draggingUpdated: forwardedDragOperation=%@", @(bridge.forwardedDragOperation));
        return bridge.forwardedDragOperation;
    }
    NSPoint windowDropPoint = [sender draggingLocation];
    NSPoint dropPoint = [self convertPoint:windowDropPoint fromView:nil];
    int dropLine = dropPoint.y / _lineHeight;
    if (dropLine != _drawingHelper.dropLine) {
        _drawingHelper.dropLine = dropLine;
        [self requestDelegateRedraw];
    }
    // Use the legacy body directly (not draggingEntered:) so the latch is not
    // re-decided mid-drag.
    return [self legacyDraggingOperationForSender:sender];
}

//
// Called when the dragged item is about to be released in our drop area.
//
- (BOOL)prepareForDragOperation:(id <NSDraggingInfo>)sender {
    BOOL result;

    // A program that accepts Kitty drag-and-drop drops handles this drag (use the
    // latched decision, matching what performDragOperation: will do).
    if ([self latchedKittyDragBridge]) {
        return YES;
    }

    // Check if parent NSTextView knows how to handle this.
    result = [super prepareForDragOperation: sender];

    // If parent class does not know how to deal with this drag type, check if we do.
    if (result != YES &&
        [self dragOperationForSender:sender] != NSDragOperationNone) {
        result = YES;
    }

    return result;
}

// Returns the drag operation to use. It is determined from the type of thing
// being dragged, the modifiers pressed, and where it's being dropped.
- (NSDragOperation)dragOperationForSender:(id<NSDraggingInfo>)sender
                       numberOfValidItems:(int *)numberOfValidItemsPtr {
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray *types = [pb types];
    NSPoint windowDropPoint = [sender draggingLocation];
    NSPoint dropPoint = [self convertPoint:windowDropPoint fromView:nil];
    int dropLine = dropPoint.y / _lineHeight;
    SCPPath *dropScpPath = [_dataSource scpPathForFile:@"" onLine:dropLine];

    // It's ok to upload if a file is being dragged in and the drop location has a remote host path.
    BOOL uploadOK = ([types containsObject:NSPasteboardTypeFileURL] && dropScpPath);

    // It's ok to paste if the the drag object is either a file or a string.
    BOOL pasteOK = !![[sender draggingPasteboard] availableTypeFromArray:@[ NSPasteboardTypeFileURL, NSPasteboardTypeString ]];

    const BOOL optionPressed = ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;
    NSDragOperation sourceMask = [sender draggingSourceOperationMask];
    DLog(@"source mask=%@, optionPressed=%@, pasteOk=%@", @(sourceMask), @(optionPressed), @(pasteOK));
    if (!optionPressed && pasteOK && (sourceMask & (NSDragOperationGeneric | NSDragOperationCopy | NSDragOperationLink)) != 0) {
        DLog(@"Allowing a filename drag");
        // No modifier key was pressed and pasting is OK, so select the paste operation.
        NSArray *filenames = [pb filenamesOnPasteboardWithShellEscaping:YES forPaste:YES];
        DLog(@"filenames=%@", filenames);
        if (numberOfValidItemsPtr) {
            if (filenames.count) {
                *numberOfValidItemsPtr = filenames.count;
            } else {
                *numberOfValidItemsPtr = 1;
            }
        }
        if (sourceMask & NSDragOperationGeneric) {
            // This is preferred since it doesn't have the green plus indicating a copy
            return NSDragOperationGeneric;
        } else if (sourceMask & NSDragOperationLink) {
            // This fixes dragging from Fork, issue 10538. Apple doesn't deign to
            // describe the purpose of NSDragOperationLink so I'll assume this isn't a crime.
            return NSDragOperationLink;
        } else {
            // Even if the source only allows copy, we allow it. See issue 4286.
            // Such sources are silly and we route around the damage.
            return NSDragOperationCopy;
        }
    } else if (optionPressed && uploadOK && (sourceMask & NSDragOperationCopy) != 0) {
        DLog(@"Allowing an upload drag");
        // Either Option was pressed or the sender allows Copy but not Generic,
        // and it's ok to upload, so select the upload operation.
        if (numberOfValidItemsPtr) {
            *numberOfValidItemsPtr = [[pb filenamesOnPasteboardWithShellEscaping:NO forPaste:YES] count];
        }
        // You have to press option to get here so Copy is the only possibility.
        return NSDragOperationCopy;
    } else {
        // No luck.
        DLog(@"Not allowing drag");
        // Report zero valid items, not the caller's -1 initializer: leaving it at
        // -1 makes AppKit draw a bogus "-1" count badge on the drag image while it
        // hovers over an area that cannot accept it (e.g. a Kitty drag-out file
        // passing back over our own window).
        if (numberOfValidItemsPtr) {
            *numberOfValidItemsPtr = 0;
        }
        return NSDragOperationNone;
    }
}

- (void)_dragImage:(id<iTermImageInfoReading>)imageInfo forEvent:(NSEvent *)theEvent {
    NSImage *icon = [imageInfo imageWithCellSize:NSMakeSize(_charWidth, _lineHeight)
                                           scale:1];

    NSData *imageData = imageInfo.data;
    if (!imageData || !icon) {
        return;
    }

    // tell our app not switch windows (currently not working)
    [NSApp preventWindowOrdering];

    // drag from center of the image
    NSPoint dragPoint = [self convertPoint:[theEvent locationInWindow] fromView:nil];

    // The cell under the pointer. Its column follows a row laid out at natural width.
    const int dragLine = dragPoint.y / _lineHeight;
    VT100GridCoord coord = VT100GridCoordMake([iTermColumnGeometry columnForX:dragPoint.x - [iTermPreferences sideMargins]
                                                                     geometry:[self columnGeometryForLine:dragLine]
                                                                    cellWidth:_charWidth
                                                         nextNeighborFraction:0],
                                              dragLine);
    const screen_char_t* theLine = [_dataSource screenCharArrayForLine:coord.y].line;
    if (theLine &&
        coord.x >= 0 &&
        coord.x < [_dataSource width] &&
        theLine[coord.x].image &&
        !theLine[coord.x].virtualPlaceholder &&
        theLine[coord.x].code == imageInfo.code) {
        // Get the cell you clicked on (small y at top of view)
        VT100GridCoord pos = GetPositionOfImageInChar(theLine[coord.x]);

        // Get the top-left origin of the image in cell coords
        VT100GridCoord imageCellOrigin = VT100GridCoordMake(coord.x - pos.x,
                                                            coord.y - pos.y);

        // Compute the pixel coordinate of the image's top left point
        NSPoint imageTopLeftPoint = [self pointForCoord:imageCellOrigin];

        // Compute the distance from the click location to the image's origin
        NSPoint offset = NSMakePoint(dragPoint.x - imageTopLeftPoint.x,
                                     dragPoint.y - imageTopLeftPoint.y);

        // Adjust the drag point so the image won't jump as soon as the drag begins.
        dragPoint.x -= offset.x;
        dragPoint.y -= offset.y;
    }

    // start the drag
    NSPasteboardItem *pbItem = [imageInfo pasteboardItem];
    NSDraggingItem *dragItem = [[[NSDraggingItem alloc] initWithPasteboardWriter:pbItem] autorelease];
    [dragItem setDraggingFrame:NSMakeRect(dragPoint.x, dragPoint.y, icon.size.width, icon.size.height)
                      contents:icon];
    NSDraggingSession *draggingSession = [self beginDraggingSessionWithItems:@[ dragItem ]
                                                                       event:theEvent
                                                                      source:self];

    draggingSession.animatesToStartingPositionsOnCancelOrFail = YES;
    draggingSession.draggingFormation = NSDraggingFormationNone;
}

- (void)_dragText:(NSString *)aString forEvent:(NSEvent *)theEvent {
    NSImage *anImage;
    int length;
    NSString *tmpString;
    NSSize imageSize;
    NSPoint dragPoint;

    length = [aString length];
    if ([aString length] > 15) {
        length = 15;
    }

    imageSize = NSMakeSize(_charWidth * length, _lineHeight);
    anImage = [[[NSImage alloc] initWithSize:imageSize] autorelease];
    [anImage lockFocus];
    if ([aString length] > 15) {
        tmpString = [NSString stringWithFormat:@"%@…",
                        [aString substringWithRange:NSMakeRange(0, 12)]];
    } else {
        tmpString = [aString substringWithRange:NSMakeRange(0, length)];
    }

    [tmpString drawInRect:NSMakeRect(0, 0, _charWidth * length, _lineHeight) withAttributes:nil];
    [anImage unlockFocus];

    // tell our app not switch windows (currently not working)
    [NSApp preventWindowOrdering];

    // drag from center of the image
    dragPoint = [self convertPoint:[theEvent locationInWindow] fromView:nil];
    dragPoint.x -= imageSize.width / 2;

    // start the drag
    NSPasteboardItem *pbItem = [[[NSPasteboardItem alloc] init] autorelease];
    [pbItem setString:aString forType:UTTypeUTF8PlainText.identifier];
    NSDraggingItem *dragItem =
        [[[NSDraggingItem alloc] initWithPasteboardWriter:pbItem] autorelease];
    [dragItem setDraggingFrame:NSMakeRect(dragPoint.x,
                                          dragPoint.y,
                                          anImage.size.width,
                                          anImage.size.height)
                      contents:anImage];
    NSDraggingSession *draggingSession = [self beginDraggingSessionWithItems:@[ dragItem ]
                                                                       event:theEvent
                                                                      source:self];

    draggingSession.animatesToStartingPositionsOnCancelOrFail = YES;
    draggingSession.draggingFormation = NSDraggingFormationNone;
}

- (NSDragOperation)dragOperationForSender:(id<NSDraggingInfo>)sender {
    return [self dragOperationForSender:sender numberOfValidItems:NULL];
}

#pragma mark NSDraggingSource

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return NSDragOperationEvery;
}

#pragma mark - File Transfer

- (BOOL)confirmUploadOfFiles:(NSArray *)files toPath:(SCPPath *)path {
    const BOOL useSSHIntegration = [_delegate textViewCanUploadOverSSHIntegrationTo:path];
    NSString *text;
    if (files.count == 0) {
        return NO;
    }
    // Bake the copy/scp verb into complete sentences rather than substituting a translated verb into
    // a translated frame (the verb's placement and any surrounding agreement differ by language). The
    // remaining %@ are self-contained values (file list, username, host, path), which is fine.
    if (files.count == 1) {
        NSString *format = useSSHIntegration
            ? NSLocalizedStringWithDefaultValue(@"PTYTextView.ConfirmCopySingle", nil, [NSBundle mainBundle], @"OK to copy\n%1$@\nto\n%2$@@%3$@:%4$@?", @"Confirmation prompt to copy a single file over SSH; %@ is the file, username, host, and path")
            : NSLocalizedStringWithDefaultValue(@"PTYTextView.ConfirmScpSingle", nil, [NSBundle mainBundle], @"OK to scp\n%1$@\nto\n%2$@@%3$@:%4$@?", @"Confirmation prompt to scp a single file; %@ is the file, username, host, and path");
        text = [NSString stringWithFormat:format,
                [files componentsJoinedByString:@", "],
                path.username, path.hostname, path.path];
    } else {
        NSString *format = useSSHIntegration
            ? NSLocalizedStringWithDefaultValue(@"PTYTextView.ConfirmCopyMultiple", nil, [NSBundle mainBundle], @"OK to copy the following files:\n%1$@\n\nto\n%2$@@%3$@:%4$@?", @"Confirmation prompt to copy multiple files over SSH; %@ is the files, username, host, and path")
            : NSLocalizedStringWithDefaultValue(@"PTYTextView.ConfirmScpMultiple", nil, [NSBundle mainBundle], @"OK to scp the following files:\n%1$@\n\nto\n%2$@@%3$@:%4$@?", @"Confirmation prompt to scp multiple files; %@ is the files, username, host, and path");
        text = [NSString stringWithFormat:format,
                [files componentsJoinedByString:@", "],
                path.username, path.hostname, path.path];
    }
    const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:@""
                                   actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                             actionMapping:nil
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:text
                               cancelLabel:iTermLocalizedCancel()
                                    window:nil];
    return (selection == kiTermWarningSelection0);
}

- (void)maybeUpload:(NSArray *)tuple {
    NSArray *propertyList = tuple[0];
    SCPPath *dropScpPath = tuple[1];
    RLog(@"Confirm upload to %@", RLogRedact(dropScpPath, @"[path]"));
    if ([self confirmUploadOfFiles:propertyList toPath:dropScpPath]) {
        RLog(@"initiating upload");
        [self.delegate uploadFiles:propertyList toPath:dropScpPath];
    }
}

- (BOOL)uploadFilenamesOnPasteboard:(NSPasteboard *)pasteboard location:(NSPoint)windowDropPoint {
    // Upload a file.
    NSArray *types = [pasteboard types];
    NSPoint dropPoint = [self convertPoint:windowDropPoint fromView:nil];
    int dropLine = dropPoint.y / _lineHeight;
    SCPPath *dropScpPath = [_dataSource scpPathForFile:@"" onLine:dropLine];
    NSArray *filenames = [pasteboard filenamesOnPasteboardWithShellEscaping:NO forPaste:NO];
    if ([types containsObject:NSPasteboardTypeFileURL] && filenames.count && dropScpPath) {
        // This is all so the mouse cursor will change to a plain arrow instead of the
        // drop target cursor.
        if (![[self window] isKindOfClass:[NSPanel class]]) {
            // Can't do this to a floating panel or we switch away from the lion fullscreen app we're over.
            [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
        }
        [[self window] makeKeyAndOrderFront:nil];
        [self performSelector:@selector(maybeUpload:)
                   withObject:@[ filenames, dropScpPath ]
                   afterDelay:0];
        return YES;
    }
    return NO;
}

//
// Called when the dragged item is released in our drop area.
//
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _drawingHelper.showDropTargets = NO;
    [self.delegate textViewDidUpdateDropTargetVisibility];

    // Route the drop per the decision latched at draggingEntered, so a mid-drag
    // Option press or a program toggling accept cannot divert it to legacy paste.
    iTermKittyDnDBridge *kittyBridge = [self latchedKittyDragBridge];
    _kittyDragRoutedForCurrentDrag = NO;  // the drag is over; clear the latch
    DLog(@"performDragOperation: kittyBridge=%@ forwardedDragOperation=%@ sourceMask=%@ modifierFlags=%@",
         kittyBridge, @(kittyBridge.forwardedDragOperation), @(sender.draggingSourceOperationMask),
         @([NSEvent modifierFlags]));
    // Honor the Option escape hatch at drop time (macOS resolves drag modifiers
    // continuously, and the release note promises "hold Option while dropping"):
    // tell the program the drag left, then fall through to the legacy path.
    if (kittyBridge && ([NSEvent modifierFlags] & NSEventModifierFlagOption)) {
        [kittyBridge draggingExited];
        kittyBridge = nil;
    }
    if (kittyBridge) {
        // The program must have accepted the drop (a nonzero operation in its
        // t=m:o reply). If it rejected, has not replied, or stopped accepting
        // mid-drag, do not deliver and do NOT fall back to the legacy paste path.
        if (kittyBridge.forwardedDragOperation == NSDragOperationNone) {
            RLog(@"Kitty DnD program has not accepted the drop; refusing");
            // The program saw enter/move events; tell it the drag left so it does
            // not stay stuck in a hover state (draggingExited: won't fire for a
            // drop released over the view, and draggingEnded: now sees the latch
            // already cleared).
            [kittyBridge draggingExited];
            return NO;
        }
        VT100GridCoord coord;
        NSPoint pixel;
        int operation;
        [self kittyDnDParamsForSender:sender coord:&coord pixel:&pixel operation:&operation];
        RLog(@"Forwarding drop to Kitty DnD program");
        // A same-session self-drag (a program dropping its own drag onto itself) is
        // refused inside the controller via its per-session guard. A drop from any
        // OTHER session (another split pane or window) is a different program and is
        // served: the spec's EPERM applies to the same kitty window (= session),
        // not the OS window.
        [kittyBridge performDropWithCellX:coord.x
                                    cellY:coord.y
                                   pixelX:(int)round(pixel.x)
                                   pixelY:(int)round(pixel.y)
                                operation:operation
                               pasteboard:sender.draggingPasteboard];
        return YES;
    }

    NSPasteboard *draggingPasteboard = [sender draggingPasteboard];
    NSDragOperation dragOperation = [sender draggingSourceOperationMask];
    RLog(@"Perform drag operation");
    if (dragOperation & (NSDragOperationCopy | NSDragOperationGeneric | NSDragOperationLink)) {
        DLog(@"Drag operation is acceptable");
        NSArray *types = [draggingPasteboard types];
        if ([types containsObject:NSPasteboardTypeFileURL]) {
            NSArray *filenames = [draggingPasteboard filenamesOnPasteboardWithShellEscaping:NO forPaste:NO];
            if (filenames.count > 0) {
                if ([NSEvent modifierFlags] & NSEventModifierFlagOption) {
                    // Option key held - upload files
                    RLog(@"Option key held, uploading files: %@", RLogRedact(filenames, @(filenames.count)));
                    NSPoint windowDropPoint = [sender draggingLocation];
                    return [self uploadFilenamesOnPasteboard:draggingPasteboard location:windowDropPoint];
                } else if ([self.delegate textViewIsOnLocalhost] ||
                           (dragOperation != NSDragOperationGeneric &&
                            [iTermAdvancedSettingsModel fileDropCoprocess].length > 0)) {
                    // On localhost, or when an explicit file-drop coprocess is configured (excluding Cmd-drag),
                    // handle the dropped files directly via fileDropCoprocess / local paste rather than
                    // intercepting with the "Paste File" dialog.
                    RLog(@"Handling dropped files directly: %@", RLogRedact(filenames, @(filenames.count)));
                    return [self pasteValuesOnPasteboard:draggingPasteboard
                                           cdToDirectory:(dragOperation == NSDragOperationGeneric)];
                } else {
                    // On remote host, show paste options dialog
                    RLog(@"On remote host, showing paste options for dropped files: %@", RLogRedact(filenames, @(filenames.count)));
                    [self.delegate textViewShowPasteOptionsForDroppedFiles:filenames];
                    return YES;
                }
            }
        }
        // Fall back to pasting text values
        RLog(@"No files, pasting text values");
        return [self pasteValuesOnPasteboard:draggingPasteboard
                               cdToDirectory:(dragOperation == NSDragOperationGeneric)];
    }
    RLog(@"Drag/drop Failing");
    return NO;
}

#pragma mark - Printing

- (void)print:(id)sender {
    NSRect visibleRect;
    int lineOffset, numLines;
    int type = sender ? [sender tag] : 0;
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];

    switch (type) {
        case 0: // visible range
            visibleRect = [[self enclosingScrollView] documentVisibleRect];
            // Starting from which line?
            lineOffset = visibleRect.origin.y / _lineHeight;
            // How many lines do we need to draw?
            numLines = visibleRect.size.height / _lineHeight;
            VT100GridCoordRange coordRange = VT100GridCoordRangeMake(0,
                                                                     lineOffset,
                                                                     [_dataSource width],
                                                                     lineOffset + numLines - 1);
            [self printContent:[extractor contentInRange:VT100GridWindowedRangeMake(coordRange, 0, 0)
                                       attributeProvider:^NSDictionary *(screen_char_t theChar, iTermExternalAttribute *ea, const iTermImmutableMetadata *metadata) {
                return [self charAttributes:theChar externalAttributes:ea metadata:metadata processed:NO elideDefaultBackgroundColor:NO];
            }
                                              nullPolicy:kiTermTextExtractorNullPolicyTreatAsSpace
                                                     pad:NO
                                      includeLastNewline:YES
                                  trimTrailingWhitespace:NO
                                            cappedAtSize:-1
                                            truncateTail:YES
                                       continuationChars:nil
                                                  coords:nil
                                       deduplicateDECDHL:YES]];
            break;
        case 1: // text selection
            [self printContent:[self selectedAttributedTextWithPad:NO]];
            break;
        case 2: // entire buffer
            [self printContent:[self attributedContent]];
            break;
    }
}

- (void)printContent:(id)content {
    [self printContent:content runOperation:^(NSPrintOperation *operation) {
        [operation runOperation];
    }];
}

- (void)printContent:(id)content runOperation:(void (^ NS_NOESCAPE)(NSPrintOperation *operation))runOperation {
    NSPrintInfo *printInfo = [NSPrintInfo sharedPrintInfo];
    [printInfo setHorizontalPagination:NSPrintingPaginationModeFit];
    [printInfo setVerticalPagination:NSPrintingPaginationModeAutomatic];
    [printInfo setVerticallyCentered:NO];

    // Create a temporary view with the contents, change to black on white, and
    // print it.
    NSRect frame = [[self enclosingScrollView] documentVisibleRect];
    NSTextView *tempView =
        [[[NSTextView alloc] initWithFrame:frame] autorelease];

    iTermPrintAccessoryViewController *accessory = nil;
    NSAttributedString *attributedString;
    if ([content isKindOfClass:[NSAttributedString class]]) {
        attributedString = content;
        accessory = [[[iTermPrintAccessoryViewController alloc] initWithNibName:@"iTermPrintAccessoryViewController"
                                                                         bundle:[NSBundle bundleForClass:self.class]] autorelease];
        accessory.userDidChangeSetting = ^() {
            NSAttributedString *theAttributedString = nil;
            if (accessory.blackAndWhite) {
                theAttributedString = [attributedString attributedStringByRemovingColor];
            } else {
                theAttributedString = attributedString;
            }
            [[tempView textStorage] setAttributedString:theAttributedString];
        };
    } else {
        NSDictionary *attributes =
            @{ NSBackgroundColorAttributeName: [NSColor textBackgroundColor],
               NSForegroundColorAttributeName: [NSColor textColor],
               NSFontAttributeName: _fontTable.asciiFont.font ?: [NSFont userFixedPitchFontOfSize:0] };
        attributedString = [[[NSAttributedString alloc] initWithString:content
                                                            attributes:attributes] autorelease];
    }
    [[tempView textStorage] setAttributedString:attributedString];

    // Now print the temporary view.
    NSPrintOperation *operation = [NSPrintOperation printOperationWithView:tempView printInfo:printInfo];
    if (accessory) {
        operation.printPanel.options = (NSPrintPanelShowsCopies |
                                        NSPrintPanelShowsPaperSize |
                                        NSPrintPanelShowsOrientation |
                                        NSPrintPanelShowsScaling |
                                        NSPrintPanelShowsPreview);
        [operation.printPanel addAccessoryController:accessory];
    }
    runOperation(operation);

    // The accessory's block refers to the accessory itself, so the two keep each other alive, along
    // with the text and the view the block uses, until the block is released. Nothing calls it once
    // the operation has finished.
    accessory.userDidChangeSetting = nil;
}

#pragma mark - NSTextInputClient

- (void)doCommandBySelector:(SEL)aSelector {
    [_keyboardHandler doCommandBySelector:aSelector];
}

- (void)insertText:(id)aString replacementRange:(NSRange)replacementRange {
    [_keyboardHandler insertText:aString replacementRange:replacementRange];
}

// Legacy NSTextInput method, probably not used by the system but used internally.
- (void)insertText:(id)aString {
    // TODO: The replacement range is wrong
    [self insertText:aString replacementRange:NSMakeRange(0, [_drawingHelper.markedText length])];
}

// TODO: Respect replacementRange
- (void)setMarkedText:(id)aString
        selectedRange:(NSRange)selRange
     replacementRange:(NSRange)replacementRange {
    DLog(@"setMarkedText%@ selectedRange%@ replacementRange:%@",
         aString, NSStringFromRange(selRange), NSStringFromRange(replacementRange));
    if ([aString isKindOfClass:[NSAttributedString class]]) {
        _drawingHelper.markedText = [[[NSAttributedString alloc] initWithString:[aString string]
                                                                     attributes:[self markedTextAttributes]] autorelease];
    } else {
        _drawingHelper.markedText = [[[NSAttributedString alloc] initWithString:aString
                                                                     attributes:[self markedTextAttributes]] autorelease];
    }
    _drawingHelper.inputMethodMarkedRange = NSMakeRange(0, [_drawingHelper.markedText length]);
    _drawingHelper.inputMethodSelectedRange = selRange;

    // Make room for rows of marked text that go below the last line.
    iTermMarkedTextLayout *layout = [self currentMarkedTextLayout];
    _drawingHelper.numberOfIMELines = layout ? MAX(0, layout.lastRow - ([_dataSource numberOfLines] - 1)) : 0;

    if (![_drawingHelper.markedText length]) {
        // The call to refresh won't invalidate the IME rect because
        // there is no IME any more. If the user backspaced over the only
        // char in the IME buffer then this causes it be erased.
        [self invalidateInputMethodEditorRect];
    }
    [_delegate refresh];
    [self scrollEnd];
}

- (void)setMarkedText:(id)aString selectedRange:(NSRange)selRange {
    [self setMarkedText:aString selectedRange:selRange replacementRange:NSMakeRange(0, 0)];
}

- (void)unmarkText {
    DLog(@"unmarkText");
    // As far as I can tell this is never called.
    _drawingHelper.inputMethodMarkedRange = NSMakeRange(0, 0);
    _drawingHelper.numberOfIMELines = 0;
    [self invalidateInputMethodEditorRect];
    [_delegate refresh];
    [self scrollEnd];
}

- (BOOL)hasMarkedText {
    return [_keyboardHandler hasMarkedText];
}

- (NSRange)markedRange {
    NSRange cursor = [self nsrangeOfCursor];
    NSRange range = NSMakeRange(cursor.location, _drawingHelper.inputMethodMarkedRange.length);
    DLog(@"markedRange->%@", NSStringFromRange(range));
    return range;
}

- (NSRange)selectedRange {
    if (_selection.hasSelection) {
        DLog(@"Use range of selection");
        // logicalSubSelections (not allSubSelections) so an IME/AX poll during an
        // in-progress bidi character drag reads logical columns, not the raw visual
        // live range.
        return [self nsRangeForAbsCoordRange:_selection.logicalSubSelections.lastObject.absRange.coordRange];
    }
    DLog(@"Use range of cursor");
    return [self nsrangeOfCursor];
}

- (NSRange)nsrangeOfCursor {
    const int y = [_dataSource cursorY] - 1;
    const int x = [_dataSource cursorX] - 1;
    const long long offset = _dataSource.totalScrollbackOverflow + _dataSource.numberOfScrollbackLines;
    VT100GridAbsCoordRange range = VT100GridAbsCoordRangeMake(x,
                                                              offset + y,
                                                              x,
                                                              offset + y);
    return [self nsRangeForAbsCoordRange:range];
}

- (NSRange)nsRangeForAbsCoordRange:(VT100GridAbsCoordRange)range {
    DLog(@"%@", VT100GridAbsCoordRangeDescription(range));
    const long long width = _dataSource.width;
    return NSMakeRange(range.start.x + range.start.y * width,
                       VT100GridAbsCoordDistance(range.start, range.end, width));
}

- (VT100GridAbsCoordRange)absCoordRangeForNSRange:(NSRange)range {
    const long long width = _dataSource.width;
    if (width <= 0) {
        return VT100GridAbsCoordRangeMake(0, 0, 0, 0);
    }
    const long long startPos = (long long)range.location;
    const long long endPos = startPos + (long long)range.length;
    return VT100GridAbsCoordRangeMake((int)(startPos % width),
                                      startPos / width,
                                      (int)(endPos % width),
                                      endPos / width);
}

- (NSArray *)validAttributesForMarkedText {
    return @[ NSForegroundColorAttributeName,
              NSBackgroundColorAttributeName,
              NSUnderlineStyleAttributeName,
              NSFontAttributeName ];
}

- (NSAttributedString *)attributedSubstringFromRange:(NSRange)theRange {
    return [self attributedSubstringForProposedRange:theRange actualRange:NULL];
}

// Returns the screen text in `range`, a range in the NSTextInputClient coordinate space (a flat grid
// of cells). The result isn't clamped to range.length: a cell can hold more than one UTF-16 code
// unit, as with a combining mark.
- (NSString *)screenTextInNSRange:(NSRange)range {
    if (_dataSource.width <= 0 || range.length == 0) {
        return nil;
    }

    // Convert NSRange to grid coordinates using the inverse of nsRangeForAbsCoordRange:.
    const long long overflow = _dataSource.totalScrollbackOverflow;
    const int numberOfLines = [_dataSource numberOfLines];
    VT100GridAbsCoordRange absRange = [self absCoordRangeForNSRange:range];

    // Clamp to available lines in the data source.
    if (absRange.start.y - overflow >= numberOfLines || absRange.end.y < overflow) {
        return nil;
    }
    if (absRange.start.y < overflow) {
        absRange.start.y = overflow;
        absRange.start.x = 0;
    }
    if (absRange.end.y - overflow >= numberOfLines) {
        absRange.end.y = overflow + numberOfLines - 1;
        absRange.end.x = _dataSource.width;
    }

    BOOL valid;
    VT100GridWindowedRange windowedRange =
        VT100GridWindowedRangeFromAbsWindowedRangeSafe(
            VT100GridAbsWindowedRangeMake(absRange, 0, 0),
            overflow,
            &valid);
    if (!valid) {
        return nil;
    }

    // Build the string one line at a time, padding each to full width with
    // spaces. The NSRange coordinate space is a flat grid (position = x + y *
    // width) with no newline characters, so we must not insert any.
    const int startLine = windowedRange.coordRange.start.y;
    const int endLine = windowedRange.coordRange.end.y;
    const int startX = windowedRange.coordRange.start.x;
    const int endX = windowedRange.coordRange.end.x;
    const int w = _dataSource.width;
    NSMutableString *result = [NSMutableString string];

    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    for (int line = startLine; line <= endLine; line++) {
        const int lineStartX = (line == startLine) ? startX : 0;
        const int lineEndX = (line == endLine) ? endX : w;
        if (lineEndX <= lineStartX) {
            continue;
        }
        VT100GridCoordRange lineRange = VT100GridCoordRangeMake(lineStartX, line,
                                                                 lineEndX, line);
        NSString *lineContent =
            [extractor contentInRange:VT100GridWindowedRangeMake(lineRange, 0, 0)
                    attributeProvider:nil
                           nullPolicy:kiTermTextExtractorNullPolicyTreatAsSpace
                                  pad:YES
                   includeLastNewline:NO
               trimTrailingWhitespace:NO
                         cappedAtSize:-1
                         truncateTail:YES
                    continuationChars:nil
                               coords:nil
                    deduplicateDECDHL:NO];
        [result appendString:lineContent];
    }
    return result;
}

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)proposedRange
                                                actualRange:(NSRangePointer)actualRange {
    DLog(@"attributedSubstringForProposedRange:%@", NSStringFromRange(proposedRange));

    // If the requested range overlaps with the IME marked text, return the
    // marked text content. Otherwise fall through to the screen buffer, which
    // Voice Control needs during composition to maintain context for spacing.
    if (_drawingHelper.markedText.length > 0) {
        NSRange mRange = [self markedRange];
        NSRange overlap = NSIntersectionRange(proposedRange, mRange);
        if (overlap.length > 0) {
            NSUInteger startInMarked = overlap.location - mRange.location;
            NSRange substringRange = NSMakeRange(startInMarked, overlap.length);
            if (actualRange) {
                *actualRange = overlap;
            }
            return [_drawingHelper.markedText attributedSubstringFromRange:substringRange];
        }
    }

    // Fall back to reading from the terminal screen buffer. This is needed for
    // Voice Control, which queries text near the cursor to decide whether to
    // insert spaces between dictation chunks.
    NSMutableString *result = [[[self screenTextInNSRange:proposedRange] mutableCopy] autorelease];
    if (!result) {
        if (actualRange) {
            *actualRange = NSMakeRange(NSNotFound, 0);
        }
        return nil;
    }

    // Clamp to the requested length.
    if (result.length > proposedRange.length) {
        [result deleteCharactersInRange:NSMakeRange(proposedRange.length,
                                                     result.length - proposedRange.length)];
    }

    if (result.length == 0) {
        if (actualRange) {
            *actualRange = NSMakeRange(NSNotFound, 0);
        }
        return nil;
    }

    if (actualRange) {
        *actualRange = NSMakeRange(proposedRange.location, result.length);
    }
    return [[[NSAttributedString alloc] initWithString:result] autorelease];
}

- (NSUInteger)characterIndexForPoint:(NSPoint)thePoint {
    // Convert a point in screen coordinates to an absolute character index
    // consistent with selectedRange/markedRange.
    const long long width = _dataSource.width;
    if (width <= 0) {
        return 0;
    }
    NSPoint localPoint = [self convertPoint:[[self window] convertPointFromScreen:thePoint]
                                   fromView:nil];
    const int line = (int)(localPoint.y / _lineHeight);
    const int clampedLine = MAX(0, MIN(line, [_dataSource numberOfLines] - 1));
    const int x = [iTermColumnGeometry columnForX:localPoint.x - [iTermPreferences sideMargins]
                                         geometry:[self columnGeometryForLine:clampedLine]
                                        cellWidth:_charWidth
                             nextNeighborFraction:0];
    const long long absY = _dataSource.totalScrollbackOverflow + clampedLine;
    return (NSUInteger)(MIN(MAX(x, 0), width - 1) + absY * width);
}

- (long)conversationIdentifier {
    return (long)self; // not sure about this
}

- (NSRect)firstRectForCharacterRange:(NSRange)theRange actualRange:(NSRangePointer)actualRange {
    // Convert absolute character range to screen coordinates.
    const long long width = _dataSource.width;
    if (width <= 0) {
        if (actualRange) {
            *actualRange = theRange;
        }
        return NSZeroRect;
    }
    VT100GridAbsCoordRange absRange = [self absCoordRangeForNSRange:theRange];
    const long long overflow = _dataSource.totalScrollbackOverflow;
    const int y = (int)(absRange.start.y - overflow - _dataSource.numberOfScrollbackLines);
    const int x = absRange.start.x;

    const NSUInteger firstLineLength = MIN(theRange.length, (NSUInteger)(width - x));
    const int line = y + [_dataSource numberOfLines] - [_dataSource height];
    iTermColumnGeometry *geometry = [self columnGeometryForLine:line];
    NSRect rect = NSMakeRect([iTermColumnGeometry xForColumn:x geometry:geometry cellWidth:_charWidth] + [iTermPreferences sideMargins],
                             (line + 1) * _lineHeight,
                             [iTermColumnGeometry widthOfColumns:x
                                                           count:(int)firstLineLength
                                                        geometry:geometry
                                                       cellWidth:_charWidth],
                             _lineHeight);
    rect.origin = [[self window] pointToScreenCoords:[self convertPoint:rect.origin toView:nil]];
    if (actualRange) {
        *actualRange = theRange;
    }

    return rect;
}

- (NSRect)firstRectForCharacterRange:(NSRange)theRange {
    return [self firstRectForCharacterRange:theRange actualRange:NULL];
}

// Returns the rect covering the selected text in screen coordinates.
// Required for dictation support on macOS 14+. Issue 5715.
- (NSRect)unionRectInVisibleSelectedRange {
    NSRange range = [self selectedRange];
    return [self firstRectForCharacterRange:range actualRange:NULL];
}

// Returns the visible document rect in screen coordinates.
// Required for dictation support on macOS 14+. Issue 5715.
- (NSRect)documentVisibleRect {
    NSRect visibleRect = self.enclosingScrollView.documentVisibleRect;
    NSRect windowRect = [self convertRect:visibleRect toView:nil];
    return [self.window convertRectToScreen:windowRect];
}

#pragma mark - Find on page

- (IBAction)performFindPanelAction:(id)sender {
    NSMenuItem *menuItem = [NSMenuItem castFrom:sender];
    if (!menuItem) {
        return;
    }
    switch ((NSFindPanelAction)menuItem.tag) {
        case NSFindPanelActionShowFindPanel:
            [self.delegate textViewShowFindPanel];
            return;

        case NSFindPanelActionSelectAll:
            [self convertMatchesToSelections];
            return;

        case NSFindPanelActionNext:
        case NSFindPanelActionReplace:
        case NSFindPanelActionPrevious:
        case NSFindPanelActionReplaceAll:
        case NSFindPanelActionReplaceAndFind:
        case NSFindPanelActionSelectAllInSelection:
        case NSFindPanelActionReplaceAllInSelection:
            // For now we use a nonstandard way of doing these things for no good reason.
            // This will be fixed over time.
            return;
        case NSFindPanelActionSetFindString: {
            NSString *selectedText = [self selectedTextWithTrailingWhitespace];
            switch ([iTermFindDriver mode]) {
                case iTermFindModeSmartCaseSensitivity:
                case iTermFindModeCaseSensitiveSubstring:
                case iTermFindModeCaseInsensitiveSubstring:
                    break;
                case iTermFindModeCaseSensitiveRegex:
                case iTermFindModeCaseInsensitiveRegex:
                    selectedText = [selectedText stringByEscapingForRegex];
                    break;

            }
            if (selectedText) {
                [[iTermFindPasteboard sharedInstance] setStringValueUnconditionally:selectedText];
                [[iTermFindPasteboard sharedInstance] updateObservers:_delegate internallyGenerated:YES];
            }
            break;
        }
    }
}

- (BOOL)findInProgress {
    return _findOnPageHelper.findInProgress;
}

- (void)removeSearchResultsInRange:(VT100GridAbsCoordRange)range {
    [_findOnPageHelper removeSearchResultsWithAbsCoordRange:range];
}

- (void)addSearchResult:(SearchResult *)searchResult {
    [_findOnPageHelper addSearchResult:searchResult width:[_dataSource width]];
}

- (BOOL)continueFind:(double *)progress range:(NSRange *)rangePtr {
    return [_findOnPageHelper continueFind:progress
                                  rangeOut:rangePtr
                                     width:[_dataSource width]
                             numberOfLines:[_dataSource numberOfLines]
                        overflowAdjustment:[_dataSource totalScrollbackOverflow] - [_dataSource scrollbackOverflow]];
}

- (void)findOnPageHelperSearchExternallyFor:(NSString *)query mode:(iTermFindMode)mode {
    [_findOnPageHelper addExternalResults:[self searchPortholesFor:query mode:mode]
                                    width:self.dataSource.width ?: 1];
}

- (void)findOnPageHelperRequestRedraw {
    [self requestDelegateRedraw];
}

- (void)findOnPageHelperRemoveExternalHighlights {
    [self removePortholeHighlights];
}

- (void)findOnPageHelperRemoveExternalHighlightsFrom:(iTermExternalSearchResult *)externalSearchResult {
    [self removePortholeHighlightsFrom:externalSearchResult];
}

- (void)selectCoordRange:(VT100GridCoordRange)range {
    [_selection clearSelection];
    VT100GridAbsCoordRange absRange = VT100GridAbsCoordRangeFromCoordRange(range, _dataSource.totalScrollbackOverflow);
    iTermSubSelection *sub =
        [iTermSubSelection subSelectionWithAbsRange:VT100GridAbsWindowedRangeMake(absRange, 0, 0)
                                               mode:kiTermSelectionModeCharacter
                                              width:_dataSource.width];
    [_selection addSubSelection:sub];
    [_delegate textViewDidSelectRangeForFindOnPage:range];
}

- (void)selectAbsWindowedCoordRange:(VT100GridAbsWindowedRange)windowedRange {
    [_selection clearSelection];
    iTermSubSelection *sub =
        [iTermSubSelection subSelectionWithAbsRange:windowedRange
                                               mode:kiTermSelectionModeCharacter
                                              width:_dataSource.width];
    [_selection addSubSelection:sub];
    [_delegate textViewDidSelectRangeForFindOnPage:VT100GridWindowedRangeFromVT100GridAbsWindowedRange(windowedRange, self.dataSource.totalScrollbackOverflow).coordRange];
}

- (NSRect)frameForCoord:(VT100GridCoord)coord {
    iTermColumnGeometry *geometry = [self columnGeometryForLine:coord.y];
    return NSMakeRect(MAX(0, floor([iTermColumnGeometry xForColumn:coord.x geometry:geometry cellWidth:_charWidth] +
                                   [iTermPreferences sideMargins])),
                      MAX(0, coord.y * _lineHeight),
                      [iTermColumnGeometry widthOfColumns:coord.x count:1 geometry:geometry cellWidth:_charWidth],
                      _lineHeight);
}

- (iTermTextExtractor *)bidiExtractor {
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    extractor.supportBidi = [iTermPreferences bidiEnabled];
    return extractor;
}

+ (VT100GridCoordRange)findOnPageSelectionRangeForLogicalMatch:(VT100GridCoordRange)logicalMatch
                                                   visualMatch:(VT100GridCoordRange)visualMatch {
    return logicalMatch;
}

- (void)findOnPageSelectRange:(VT100GridCoordRange)logicalRange
                logicalWindow:(VT100GridRange)logicalWindow
                      wrapped:(BOOL)wrapped {
    // The visual range is used only for the on-screen find indicator. The
    // selection is stored logically, so it must select the logical range.
    const VT100GridCoordRange visualRange = [self.bidiExtractor visualRangeForLogical:logicalRange];
    const VT100GridCoordRange selectionRange =
        [PTYTextView findOnPageSelectionRangeForLogicalMatch:logicalRange visualMatch:visualRange];
    const VT100GridWindowedRange indicatorWindowedRange = VT100GridWindowedRangeMake(visualRange,
                                                                                     logicalWindow.location,
                                                                                     logicalWindow.length);
    const VT100GridWindowedRange selectionWindowedRange = VT100GridWindowedRangeMake(selectionRange,
                                                                                     logicalWindow.location,
                                                                                     logicalWindow.length);
    if (logicalWindow.length > 0) {
        VT100GridAbsWindowedRange absWindowedRange =
            VT100GridAbsWindowedRangeFromRelative(selectionWindowedRange,
                                                  _dataSource.totalScrollbackOverflow);
        [self selectAbsWindowedCoordRange:absWindowedRange];
    } else {
        [self selectCoordRange:selectionRange];
    }
    // Let the scrollview scroll if needs to before showing the find indicator. The range is
    // only valid at the current width, so skip the indicator if the width changes first.
    const int widthAtSelection = [_dataSource width];
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self.dataSource width] != widthAtSelection) {
            DLog(@"Width changed from %@ to %@ before showing find indicator for %@. Skip it.",
                 @(widthAtSelection), @([self.dataSource width]), VT100GridWindowedRangeDescription(indicatorWindowedRange));
            return;
        }
        [self.delegate textViewShowFindIndicator:indicatorWindowedRange];
    });
    if (!wrapped) {
        [self requestDelegateRedraw];
    }
}

- (VT100GridCoordRange)findOnPageSelectExternalResult:(iTermExternalSearchResult *)result {
    return [self selectExternalSearchResult:result multiple:NO scroll:YES];
}

- (void)findOnPageDidWrapForwards:(BOOL)directionIsForwards {
    if (directionIsForwards) {
        [self beginFlash:kiTermIndicatorWrapToTop];
    } else {
        [self beginFlash:kiTermIndicatorWrapToBottom];
    }
}

- (void)findOnPageRevealRange:(VT100GridCoordRange)range {
    const VT100GridRange visibleLines = [self rangeOfVisibleLines];
    const VT100GridCoordRange visibleRange = VT100GridCoordRangeMake(0,
                                                                     visibleLines.location,
                                                                     _dataSource.width,
                                                                     VT100GridRangeMax(visibleLines));
    if (VT100GridCoordRangeContainsCoord(visibleRange, range.start) &&
        VT100GridCoordRangeContainsCoord(visibleRange, range.end)) {
        DLog(@"Entire range %@ is visible within %@ so don't scroll",
             VT100GridCoordRangeDescription(range),
             VT100GridCoordRangeDescription(visibleRange));
        [self requestDelegateRedraw];
        return;
    }
    // Lock scrolling after finding text
    [self cancelMomentumScroll];
    [self lockScroll];

    [self scrollToCenterLine:range.end.y];
    [self requestDelegateRedraw];
}

- (void)findOnPageFailed {
    [_selection clearSelection];
    [self requestDelegateRedraw];
}

- (long long)findOnPageOverflowAdjustment {
    return [_dataSource totalScrollbackOverflow] - [_dataSource scrollbackOverflow];
}

- (void)resetFindCursor {
    [_findOnPageHelper resetFindCursor];
}

- (void)findString:(NSString *)aString
  forwardDirection:(BOOL)direction
              mode:(iTermFindMode)mode
        withOffset:(int)offset
scrollToFirstResult:(BOOL)scrollToFirstResult
             force:(BOOL)force
extendResultsAcrossSoftBoundaries:(BOOL)extendResultsAcrossSoftBoundaries {
    DLog(@"begin self=%@ aString=%@", self, aString);
    [_findOnPageHelper findString:aString
                 forwardDirection:direction
                             mode:mode
                       withOffset:offset
                     searchEngine:_dataSource.searchEngine
                    numberOfLines:_dataSource.numberOfLines
          totalScrollbackOverflow:_dataSource.totalScrollbackOverflow
              scrollToFirstResult:scrollToFirstResult
                            force:force
  extendResultsAcrossSoftBoundaries:extendResultsAcrossSoftBoundaries];
}

- (void)clearHighlights:(BOOL)resetContext {
    DLog(@"begin");
    [_findOnPageHelper clearHighlights];
    if (resetContext) {
        [_findOnPageHelper resetSearchEngine];
    } else {
        [_findOnPageHelper removeAllSearchResults];
    }
}

- (NSRange)findOnPageRangeOfVisibleLines {
    return NSMakeRange(_dataSource.totalScrollbackOverflow, _dataSource.numberOfLines);
}

- (void)findOnPageLocationsDidChange {
    [_delegate textViewFindOnPageLocationsDidChange];
}

- (void)findOnPageSelectedResultDidChange {
    [_delegate textViewFindOnPageSelectedResultDidChange];
}

#pragma mark - Services

- (id)validRequestorForSendType:(NSString *)sendType returnType:(NSString *)returnType {
    NSSet *acceptedReturnTypes = [NSSet setWithArray:@[ UTTypeUTF8PlainText.identifier,
                                                        NSPasteboardTypeString ]];
    NSSet *acceptedSendTypes = nil;
    if ([_selection hasSelection] && [_selection length] <= [_dataSource width] * 10000) {
        acceptedSendTypes = acceptedReturnTypes;
    }
    if ((sendType == nil || [acceptedSendTypes containsObject:sendType]) &&
        (returnType == nil || [acceptedReturnTypes containsObject:returnType])) {
        return self;
    } else {
        return nil;
    }
}

- (BOOL)writeSelectionToPasteboard:(NSPasteboard *)pboard types:(NSArray *)types {
    // It is agonizingly slow to copy hundreds of thousands of lines just because the context
    // menu is opening. Services use this to get access to the clipboard contents but
    // it's lousy to hang for a few minutes for a feature that won't be used very much, esp. for
    // such large selections. In OS 10.9 this is called when opening the context menu, even though
    // it is deprecated by 10.9.
    NSString *copyString =
        [self selectedTextCappedAtSize:[iTermAdvancedSettingsModel maximumBytesToProvideToServices]];

    if (copyString && [copyString length] > 0) {
        [pboard declareTypes:@[ NSPasteboardTypeString ] owner:self];
        [pboard setString:copyString forType:NSPasteboardTypeString];
        return YES;
    }

    return NO;
}

- (BOOL)readSelectionFromPasteboard:(NSPasteboard *)pboard {
    NSString *string = [pboard stringForType:NSPasteboardTypeString];
    if (string.length) {
        [_delegate insertText:string];
        return YES;
    } else {
        return NO;
    }
}

#pragma mark - Miscellaneous APIs

// This textview is about to be hidden behind another tab.
- (void)aboutToHide {
    [_selectionScrollHelper mouseUp];
}

#pragma mark - Find Cursor

- (iTermColumnGeometry *)columnGeometryForLine:(int)line {
    // Not self.drawingHelper, which configures the helper again: this is called on mouse moves,
    // and should match what was last drawn anyway.
    return [_drawingHelper naturalWidthGeometryForLineNumber:line
                                                       width:[_dataSource width]
                                               numberOfLines:[_dataSource numberOfLines]];
}

- (iTermColumnGeometry *)offscreenColumnGeometryForLine:(int)line {
    return [_drawingHelper naturalWidthGeometryForDataSourceLineNumber:line
                                                                 width:[_dataSource width]
                                                         numberOfLines:[_dataSource numberOfLines]];
}

- (NSRect)rectForCoord:(VT100GridCoord)coord {
    iTermColumnGeometry *geometry = [self columnGeometryForLine:coord.y];
    return NSMakeRect([iTermPreferences sideMargins] + [iTermColumnGeometry xForColumn:coord.x
                                                                              geometry:geometry
                                                                             cellWidth:_charWidth],
                      coord.y * _lineHeight,
                      [iTermColumnGeometry widthOfColumns:coord.x count:1 geometry:geometry cellWidth:_charWidth],
                      _lineHeight);
}

- (NSRect)rectForGridCoord:(VT100GridCoord)coord {
    const int firstGridLine = [_dataSource numberOfLines] - [_dataSource height];
    return [self rectForCoord:VT100GridCoordMake(coord.x, firstGridLine + coord.y)];
}

- (NSRect)cursorFrame {
    return [self rectForGridCoord:VT100GridCoordMake(_dataSource.cursorX - 1,
                                                     _dataSource.cursorY - 1)];
}

- (CGFloat)verticalOffset {
    return self.frame.size.height - NSMaxY(self.enclosingScrollView.documentVisibleRect);
}

- (NSPoint)gridOriginInView:(NSView *)view {
    NSRect rect = [self rectForGridCoord:VT100GridCoordMake(0, 0)];
    // Where the grid is when scrolled to the bottom, not where scrollback has moved it.
    rect.origin.y -= [self verticalOffset];
    return [self convertPoint:rect.origin toView:view];
}

// The center of the cursor in this view's coordinates.
- (NSPoint)cursorCenter {
    NSPoint cursorCenter;
    if ([self hasMarkedText]) {
        cursorCenter = _drawingHelper.imeCursorLastPos;
        cursorCenter.x += _charWidth / 2;
    } else {
        // The cursor's cell can be narrower or wider than usual in a row laid out at natural width.
        const NSRect frame = [self cursorFrame];
        cursorCenter = NSMakePoint(NSMidX(frame), NSMinY(frame));
    }
    cursorCenter.y += _lineHeight / 2;
    return cursorCenter;
}

- (NSPoint)cursorCenterInScreenCoords {
    NSPoint cursorCenterInWindowCoords = [self convertPoint:[self cursorCenter] toView:nil];
    return  [[self window] pointToScreenCoords:cursorCenterInWindowCoords];
}

// Returns the location of the cursor relative to the origin of self.findCursorWindow.
- (NSPoint)cursorCenterInFindCursorWindowCoords {
    NSPoint centerInScreenCoords = [self cursorCenterInScreenCoords];
    return [_findCursorWindow pointFromScreenCoords:centerInScreenCoords];
}

// Returns the proper frame for self.findCursorWindow, including every screen that the
// "hole" will be in.
- (NSRect)cursorScreenFrame {
    NSRect frame = NSZeroRect;
    for (NSScreen *aScreen in [NSScreen screens]) {
        NSRect screenFrame = [aScreen frame];
        if (NSIntersectsRect([[self window] frame], screenFrame)) {
            frame = NSUnionRect(frame, screenFrame);
        }
    }
    if (NSEqualRects(frame, NSZeroRect)) {
        frame = [[self window] frame];
    }
    return frame;
}

- (void)createFindCursorWindowWithFireworks:(BOOL)forceFireworks {
    [self scrollRectToVisible:[self cursorFrame]];
    self.findCursorWindow = [[[NSWindow alloc] initWithContentRect:NSZeroRect
                                                         styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered
                                                             defer:YES] autorelease];
    [_findCursorWindow setLevel:NSFloatingWindowLevel];
    NSRect screenFrame = [self cursorScreenFrame];
    [_findCursorWindow setFrame:screenFrame display:YES];
    _findCursorWindow.backgroundColor = [NSColor clearColor];
    _findCursorWindow.opaque = NO;
    [_findCursorWindow makeKeyAndOrderFront:nil];

    if (forceFireworks) {
        self.findCursorView = [iTermFindCursorView newFireworksViewWithFrame:NSMakeRect(0,
                                                                                        0,
                                                                                        screenFrame.size.width,
                                                                                        screenFrame.size.height)];
    } else {
        self.findCursorView = [[iTermFindCursorView alloc] initWithFrame:NSMakeRect(0,
                                                                                    0,
                                                                                    screenFrame.size.width,
                                                                                    screenFrame.size.height)];
    }
    _findCursorView.delegate = self;
    NSPoint p = [self cursorCenterInFindCursorWindowCoords];
    _findCursorView.cursorPosition = p;
    [_findCursorWindow setContentView:_findCursorView];
}

- (void)beginFindCursor:(BOOL)hold {
    [self beginFindCursor:hold forceFireworks:NO];
}

- (void)beginFindCursor:(BOOL)hold forceFireworks:(BOOL)forceFireworks {
    _cursorVisible = YES;
    [self requestDelegateRedraw];
    if (!_findCursorView) {
        [_delegate textViewFindCursorWillShowAtLocationInWindow:[self convertPoint:[self cursorCenter] toView:nil]];
        [self createFindCursorWindowWithFireworks:forceFireworks];
    }
    if (hold) {
        [_findCursorView startTearDownTimer];
    } else {
        [_findCursorView stopTearDownTimer];
    }
    _findCursorView.autohide = NO;
}

- (void)placeFindCursorOnAutoHide {
    _findCursorView.autohide = YES;
}

- (BOOL)isFindingCursor {
    return _findCursorView != nil;
}

- (void)findCursorViewDismiss {
    [self endFindCursor];
}

- (void)endFindCursor {
    if (_findCursorView) {
        [_delegate textViewFindCursorDidEnd];
    }
    [NSAnimationContext beginGrouping];
    NSWindow *theWindow = [_findCursorWindow retain];
    [[NSAnimationContext currentContext] setCompletionHandler:^{
        [theWindow close];  // This sends release to the window
    }];
    [[_findCursorWindow animator] setAlphaValue:0];
    [NSAnimationContext endGrouping];

    [_findCursorView stopTearDownTimer];
    self.findCursorWindow = nil;
    _findCursorView.stopping = YES;
    self.findCursorView = nil;
}

- (void)setFindCursorView:(iTermFindCursorView *)view {
    [_findCursorView autorelease];
    _findCursorView = [view retain];
}

- (void)showFireworks {
    [self beginFindCursor:YES forceFireworks:YES];
    [self placeFindCursorOnAutoHide];
}

#pragma mark - Semantic History Delegate

- (void)semanticHistoryLaunchCoprocessWithCommand:(NSString *)command {
    [_delegate launchCoprocessWithCommand:command];
}

- (void)semanticHistorySendText:(NSString *)text {
    [_delegate sendText:text escaping:iTermSendTextEscapingVim];
}

- (PTYFontInfo *)getFontForChar:(UniChar)ch
                      isComplex:(BOOL)isComplex
                     renderBold:(BOOL *)renderBold
                   renderItalic:(BOOL *)renderItalic
                       remapped:(UTF32Char *)remapped {
    return [_fontTable fontForCharacter:isComplex ? [CharToStr(ch, isComplex) longCharacterAtIndex:0] : ch
                            useBoldFont:_useBoldFont
                          useItalicFont:_useItalicFont
                             renderBold:renderBold
                           renderItalic:renderItalic
                               remapped:remapped];
}

#pragma mark - Miscellaneous Notifications

- (void)applicationDidResignActive:(NSNotification *)notification {
    DLog(@"applicationDidResignActive: reset _numTouches to 0");
    _mouseHandler.numTouches = 0;
    [_webQuickLook deactivated];
}

- (void)redrawTerminalsNotification:(NSNotification *)notification {
    [self requestDelegateRedraw];
}

- (void)refreshTerminal:(NSNotification *)notification {
    [self requestDelegateRedraw];
}

#pragma mark - iTermSelectionDelegate

- (void)selectionDidChange:(iTermSelection *)selection {
    DLog(@"selectionDidChange to %@", selection);
    if (selection != _selection && selection != _oldSelection) {
        DLog(@"Not my selection. Ignore it.");
        return;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:PTYTextViewSelectionDidChangeNotification
                                                        object:self];
    if (!_selection.live && selection.hasSelection) {
        iTermPromise<NSString *> *promise = [self recordSelection:selection];
        [promise onQueue:dispatch_get_main_queue() then:^(NSString * _Nonnull value) {
            DLog(@"Update scope variables for selection");
            [_delegate textViewSelectionDidChangeToTruncatedString:value];
        }];
    } else {
        [_delegate textViewSelectionDidChangeToTruncatedString:@""];
    }
    [self removePortholeSelections];
    [self requestDelegateRedraw];
    DLog(@"Selection did change: selection=%@. stack=%@",
         selection, [NSThread callStackSymbols]);
}

- (void)liveSelectionDidEnd {
    if ([self _haveShortSelection] && [iTermAdvancedSettingsModel autoSearch]) {
        NSString *selection = [self selectedText];
        if (selection) {
            [[iTermFindPasteboard sharedInstance] setStringValueUnconditionally:selection];
            [[iTermFindPasteboard sharedInstance] updateObservers:_delegate internallyGenerated:YES];
        }
    }
    [self.delegate textViewLiveSelectionDidEnd];
}

- (NSIndexSet *)selectionLogicalIndexesForVisualRange:(NSRange)visualRange
                                       onAbsoluteLine:(long long)absLine {
    const long long line = absLine - _dataSource.totalScrollbackOverflow;
    if (line < 0 || line > INT_MAX || ![iTermPreferences bidiEnabled]) {
        return [NSIndexSet indexSetWithIndexesInRange:visualRange];
    }
    iTermBidiDisplayInfo *bidi = [_dataSource bidiInfoForLine:line];
    if (!bidi) {
        return [NSIndexSet indexSetWithIndexesInRange:visualRange];
    }
    NSMutableIndexSet *logical = [NSMutableIndexSet indexSet];
    const NSUInteger count = bidi.numberOfCells;
    for (NSUInteger v = visualRange.location; v < NSMaxRange(visualRange); v++) {
        if (v < count) {
            [logical addIndex:[bidi logicalForVisual:(int)v]];
        } else {
            // Beyond the mapped cells: identity, like a left-to-right line.
            [logical addIndex:v];
        }
    }
    return logical;
}

- (BOOL)selectionParagraphIsRTLOnAbsoluteLine:(long long)absLine {
    const long long line = absLine - _dataSource.totalScrollbackOverflow;
    if (line < 0 || line > INT_MAX || ![iTermPreferences bidiEnabled]) {
        return NO;
    }
    return [_dataSource bidiInfoForLine:line].paragraphIsRTL;
}

- (VT100GridRange)selectionRangeOfTerminalNullsOnAbsoluteLine:(long long)absLineNumber {
    const long long lineNumber = absLineNumber - _dataSource.totalScrollbackOverflow;
    if (lineNumber < 0 || lineNumber > INT_MAX) {
        return VT100GridRangeMake(0, 0);
    }
    if ([_dataSource bidiInfoForLine:lineNumber] != nil) {
        // TODO: This is a hack. A proper fix would give iTermSelection the ability to extend selection leftwards for lines that are right-justified.
        return VT100GridRangeMake(_dataSource.width, 0);
    }

    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    int length = [extractor lengthOfLine:lineNumber];
    int width = [_dataSource width];
    return VT100GridRangeMake(length, width - length);
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForParentheticalAt:(VT100GridAbsCoord)absCoord {
    BOOL ok;
    const VT100GridCoord coord = VT100GridCoordFromAbsCoord(absCoord, _dataSource.totalScrollbackOverflow, &ok);
    if (!ok) {
        const long long totalScrollbackOverflow = _dataSource.totalScrollbackOverflow;
        return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, totalScrollbackOverflow, 0, totalScrollbackOverflow), 0, 0);
    }
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    [extractor restrictToLogicalWindowIncludingCoord:coord];
    const VT100GridWindowedRange relative = [extractor rangeOfParentheticalSubstringAtLocation:coord];
    return VT100GridAbsWindowedRangeFromWindowedRange(relative, _dataSource.totalScrollbackOverflow);
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForWordAt:(VT100GridAbsCoord)absCoord {
    BOOL ok;
    const VT100GridCoord coord = VT100GridCoordFromAbsCoord(absCoord, _dataSource.totalScrollbackOverflow, &ok);
    const long long totalScrollbackOverflow = _dataSource.totalScrollbackOverflow;
    if (!ok) {
        return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, totalScrollbackOverflow, 0, totalScrollbackOverflow), 0, 0);
    }
    VT100GridWindowedRange range;
    [self getWordForX:coord.x
                    y:coord.y
                range:&range
      respectDividers:[self liveSelectionRespectsSoftBoundaries]];
    return VT100GridAbsWindowedRangeFromWindowedRange(range, totalScrollbackOverflow);
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForSmartSelectionAt:(VT100GridAbsCoord)absCoord {
    VT100GridAbsWindowedRange absRange;
    [_urlActionHelper smartSelectAtAbsoluteCoord:absCoord
                                              to:&absRange
                                ignoringNewlines:NO
                                  actionRequired:NO
                                 respectDividers:[self liveSelectionRespectsSoftBoundaries]];
    return absRange;
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForWrappedLineAt:(VT100GridAbsCoord)absCoord {
    __block VT100GridWindowedRange relativeRange = { 0 };
    const BOOL ok =
    [self withRelativeCoord:absCoord block:^(VT100GridCoord coord) {
        iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
        if ([self liveSelectionRespectsSoftBoundaries]) {
            [extractor restrictToLogicalWindowIncludingCoord:coord];
        }
        relativeRange = [extractor rangeForWrappedLineEncompassing:coord
                                              respectContinuations:NO
                                                          maxChars:-1];
    }];
    const long long totalScrollbackOverflow = _dataSource.totalScrollbackOverflow;
    if (!ok) {
        return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, totalScrollbackOverflow, 0, totalScrollbackOverflow), 0, 0);
    }
    return VT100GridAbsWindowedRangeFromWindowedRange(relativeRange, totalScrollbackOverflow);
}

- (int)selectionViewportWidth {
    return [_dataSource width];
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForLineAt:(VT100GridAbsCoord)absCoord {
    __block VT100GridAbsWindowedRange result = { 0 };
    const long long totalScrollbackOverflow = _dataSource.totalScrollbackOverflow;
    const BOOL ok =
    [self withRelativeCoord:absCoord block:^(VT100GridCoord coord) {
        if (![self liveSelectionRespectsSoftBoundaries]) {
            result = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0,
                                                                              absCoord.y,
                                                                              [_dataSource width],
                                                                              absCoord.y),
                                                   0, 0);
            return;
        }
        iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
        [extractor restrictToLogicalWindowIncludingCoord:coord];
        result = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(extractor.logicalWindow.location,
                                                                          absCoord.y,
                                                                          VT100GridRangeMax(extractor.logicalWindow) + 1,
                                                                          absCoord.y),
                                          extractor.logicalWindow.location,
                                          extractor.logicalWindow.length);
    }];
    if (!ok) {
        return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, totalScrollbackOverflow, 0, totalScrollbackOverflow), 0, 0);
    }
    return result;
}

- (VT100GridAbsCoord)selectionPredecessorOfAbsCoord:(VT100GridAbsCoord)absCoord {
    __block VT100GridAbsCoord result = { 0 };
    const long long totalScrollbackOverflow = _dataSource.totalScrollbackOverflow;
    const BOOL ok =
    [self withRelativeCoord:absCoord block:^(VT100GridCoord relativeCoord) {
        VT100GridCoord coord = relativeCoord;
        const screen_char_t *theLine;
        do {
            coord.x--;
            if (coord.x < 0) {
                coord.x = [_dataSource width] - 1;
                coord.y--;
                if (coord.y < 0) {
                    coord.x = coord.y = 0;
                    break;
                }
             }

            theLine = [_dataSource screenCharArrayForLine:coord.y].line;
        } while (ScreenCharIsDWC_RIGHT(theLine[coord.x]) || ScreenCharIsDWL_SPACER(theLine[coord.x]));
        result = VT100GridAbsCoordFromCoord(coord, totalScrollbackOverflow);
    }];
    if (!ok) {
        return VT100GridAbsCoordMake(0, totalScrollbackOverflow);
    }
    return result;
}

- (long long)selectionTotalScrollbackOverflow {
    return _dataSource.totalScrollbackOverflow;
}

- (NSIndexSet *)selectionIndexesOnAbsoluteLine:(long long)absLine
                           containingCharacter:(unichar)c
                                       inRange:(NSRange)range {
    const long long totalScrollbackOverflow = _dataSource.totalScrollbackOverflow;
    if (absLine < totalScrollbackOverflow || absLine - totalScrollbackOverflow > INT_MAX) {
        return nil;
    }
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    return [extractor indexesOnLine:absLine - totalScrollbackOverflow
                containingCharacter:c
                            inRange:range];
}

#pragma mark - iTermColorMapDelegate

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap didChangeColorForKey:(iTermColorMapKey)theKey from:(NSColor *)before to:(NSColor *)after {
    if (theKey == kColorMapBackground) {
        [self updateScrollerForBackgroundColor];
        [[self enclosingScrollView] setBackgroundColor:[colorMap colorForKey:theKey]];
        [self recomputeBadgeLabel];
        [_delegate textViewBackgroundColorDidChangeFrom:before to:after];
        [_delegate textViewProcessedBackgroundColorDidChange];
    } else if (theKey == kColorMapForeground) {
        [self recomputeBadgeLabel];
        [_delegate textViewForegroundColorDidChangeFrom:before to:after];
    } else if (theKey == kColorMapCursor) {
        [_delegate textViewCursorColorDidChangeFrom:before to:after];
    } else if (theKey == kColorMapSelection) {
        _drawingHelper.unfocusedSelectionColor = [[_colorMap colorForKey:theKey] colorDimmedBy:2.0/3.0
                                                                              towardsGrayLevel:0.5];
    }
    [self updatePortholeColorsWithUseSelectedTextColor:[_delegate textViewShouldUseSelectedTextColor]
                                           deferUpdate:YES];
    [self requestDelegateRedraw];
}

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap
    dimmingAmountDidChangeTo:(double)dimmingAmount {
    [_delegate textViewProcessedBackgroundColorDidChange];
    [self requestDelegateRedraw];
    [self setNeedsDisplay:YES];
}

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap
    mutingAmountDidChangeTo:(double)mutingAmount {
    [_delegate textViewProcessedBackgroundColorDidChange];
    [self requestDelegateRedraw];
    [self setNeedsDisplay:YES];
}

#pragma mark - iTermIndicatorsHelperDelegate

- (NSColor *)indicatorFullScreenFlashColor {
    return [self defaultTextColor];
}

- (void)indicatorNeedsDisplay {
    [self requestDelegateRedraw];
}

#pragma mark - Mouse reporting

- (NSRect)liveRect {
    int numLines = [_dataSource numberOfLines];
    NSRect rect;
    int height = [_dataSource height];
    rect.origin.y = numLines - height;
    rect.origin.y *= _lineHeight;
    rect.origin.x = [iTermPreferences sideMargins];
    rect.size.width = _charWidth * [_dataSource width];
    rect.size.height = _lineHeight * [_dataSource height];
    return rect;
}

- (NSPoint)pointForEvent:(NSEvent *)event {
    return [self convertPoint:[event locationInWindow] fromView:nil];
}

#pragma mark - Selection Scroll

- (void)selectionScrollWillStart {
    PTYScroller *scroller = (PTYScroller *)self.enclosingScrollView.verticalScroller;
    scroller.userScroll = YES;
    [_mouseHandler selectionScrollWillStart];
}

#pragma mark - Color

- (NSColor*)colorForCode:(int)theIndex
                   green:(int)green
                    blue:(int)blue
               colorMode:(ColorMode)theMode
                    bold:(BOOL)isBold
                   faint:(BOOL)isFaint
            isBackground:(BOOL)isBackground {
    iTermColorMapKey key = [self colorMapKeyForCode:theIndex
                                              green:green
                                               blue:blue
                                          colorMode:theMode
                                               bold:isBold
                                       isBackground:isBackground];
    NSColor *color;
    iTermColorMap *colorMap = self.colorMap;
    if (isBackground) {
        color = [colorMap colorForKey:key];
    } else {
        color = [self.colorMap colorForKey:key];
        if (isFaint) {
            color = [color colorWithAlphaComponent:self.colorMap.faintTextAlpha];
        }
    }
    return color;
}

- (iTermColorMapKey)colorMapKeyForCode:(int)code
                                 green:(int)green
                                  blue:(int)blue
                             colorMode:(ColorMode)mode
                                  bold:(BOOL)isBold
                          isBackground:(BOOL)isBackground {
    return [_colorMap keyForColor:code
                            green:green
                             blue:blue
                        colorMode:mode
                             bold:isBold
                     isBackground:isBackground
               useCustomBoldColor:self.useCustomBoldColor
                     brightenBold:self.brightenBold];
}

#pragma mark - iTermTextDrawingHelperDelegate

- (void)drawingHelperDrawBackgroundImageInRect:(NSRect)rect
                        blendDefaultBackground:(BOOL)blend
                                 virtualOffset:(CGFloat)virtualOffset {
    [_delegate textViewDrawBackgroundImageInView:self
                                        viewRect:rect
                          blendDefaultBackground:blend
                                   virtualOffset:virtualOffset];
}

- (id<iTermMark>)drawingHelperMarkOnLine:(int)line {
    return [_dataSource drawableMarkOnLine:line];
}

- (const screen_char_t *)drawingHelperLineAtIndex:(int)line {
    return [_dataSource screenCharArrayForLine:line].line;
}

- (id<iTermExternalAttributeIndexReading>)drawingHelperExternalAttributesOnLine:(int)lineNumber {
    return [_dataSource externalAttributeIndexForLine:lineNumber];
}

- (iTermImmutableMetadata)drawingHelperMetadataOnLine:(int)lineNumber {
    return [_dataSource metadataOnLine:lineNumber];
}

- (const screen_char_t *)drawingHelperLineAtScreenIndex:(int)line {
    return [_dataSource screenCharArrayAtScreenIndex:line].line;
}

- (NSArray *)drawingHelperCharactersWithNotesOnLine:(int)line {
    return [_dataSource charactersWithNotesOnLine:line];
}

- (void)drawingHelperUpdateFindCursorView {
    if ([self isFindingCursor]) {
        NSPoint cp = [self cursorCenterInFindCursorWindowCoords];
        if (!NSEqualPoints(_findCursorView.cursorPosition, cp)) {
            _findCursorView.cursorPosition = cp;
            [_findCursorView setNeedsDisplay:YES];
        }
    }
}

- (NSDate *)drawingHelperTimestampForLine:(int)line {
    return [self.dataSource timestampForLine:line];
}

- (NSColor *)drawingHelperColorForCode:(int)theIndex
                                 green:(int)green
                                  blue:(int)blue
                             colorMode:(ColorMode)theMode
                                  bold:(BOOL)isBold
                                 faint:(BOOL)isFaint
                          isBackground:(BOOL)isBackground {
    return [self colorForCode:theIndex
                        green:green
                         blue:blue
                    colorMode:theMode
                         bold:isBold
                        faint:isFaint
                 isBackground:isBackground];
}

- (PTYFontInfo *)drawingHelperFontForChar:(UniChar)ch
                                isComplex:(BOOL)isComplex
                               renderBold:(BOOL *)renderBold
                             renderItalic:(BOOL *)renderItalic
                                 remapped:(UTF32Char *)remapped {
    return [self getFontForChar:ch
                      isComplex:isComplex
                     renderBold:renderBold
                   renderItalic:renderItalic
                       remapped:remapped];
}

- (NSData *)drawingHelperMatchesOnLine:(int)line {
    return _findOnPageHelper.highlightMap[@(line + _dataSource.totalScrollbackOverflow)];
}

- (void)drawingHelperDidFindRunOfAnimatedCellsStartingAt:(VT100GridCoord)coord
                                                ofLength:(int)length {
    [_dataSource setRangeOfCharsAnimated:NSMakeRange(coord.x, length) onLine:coord.y];
}

- (NSString *)drawingHelperLabelForDropTargetOnLine:(int)line {
    SCPPath *scpFile = [_dataSource scpPathForFile:@"" onLine:line];
    if (!scpFile) {
        return nil;
    }
    return [NSString stringWithFormat:@"%@@%@:%@", scpFile.username, scpFile.hostname, scpFile.path];
}

- (BOOL)drawingHelperShouldPadBackgrounds:(out NSSize *)padding {
    return NO;
}

- (NSArray<iTermTerminalButton *> *)drawingHelperTerminalButtons {
    return [self terminalButtons];
}

- (iTermBidiDisplayInfo * _Nullable)drawingHelperBidiInfoForLine:(int)line {
    return [self.dataSource bidiInfoForLine:line];
}

- (BOOL)drawingHelperIsFirstLineOfBlock:(int)line {
    return [self.dataSource isFirstLineOfBlock:line];
}

- (BOOL)drawingHelperSlideAnimationInProgress {
    return _cursorSlideAnimator.animationInProgress;
}

- (VT100GridAbsCoord)absCoordForButton:(iTermTerminalButton *)button {
    if (!button.mark) {
        NSInteger y = button.transientAbsY;
        if (y >= 0) {
            // -1 means go in the right margin
            return VT100GridAbsCoordMake(-1, y);
        }
    }
    iTermTerminalMarkButton *markButton = [iTermTerminalMarkButton castFrom:button];
    id<iTermMark> mark = button.mark;
    if (markButton.shouldFloat) {
        const VT100GridAbsCoordRange markAbsCoordRange = [_delegate textViewCoordRangeForCommandAndOutputAtMark:mark];
        const NSRange markRange = NSMakeRange(markAbsCoordRange.start.y,
                                              markAbsCoordRange.end.y - markAbsCoordRange.start.y + 1);
        const NSRange visibleRange = [self visibleAbsoluteRangeIncludingOffscreenCommandLineIfVisible:NO];
        if (visibleRange.location == NSNotFound) {
            return VT100GridAbsCoordMake(-1, -1);
        }
        const NSRange intersectionRange = NSIntersectionRange(markRange, visibleRange);
        return VT100GridAbsCoordMake(self.dataSource.width + markButton.dx,
                                     intersectionRange.location);
    }
    Interval *interval = mark.entry.interval;
    if (!interval) {
        return VT100GridAbsCoordMake(-1, -1);
    }
    const VT100GridAbsCoord markCoord = [self.dataSource absCoordRangeForInterval:interval].start;
    if (markButton) {
        return VT100GridAbsCoordMake(self.dataSource.width + markButton.dx, markCoord.y - 1);
    }
    return markCoord;
}

// Does not include hover buttons.
- (NSArray<iTermTerminalButton *> *)terminalButtons {
    if (_terminalButtonsCacheDepth == 0) {
        return [self computeTerminalButtons];
    }
    if (!_cachedTerminalButtons) {
        _cachedTerminalButtons = [[self computeTerminalButtons] retain];
    }
    return _cachedTerminalButtons;
}

- (NSArray<iTermTerminalButton *> *)computeTerminalButtons {
    NSMutableArray<iTermTerminalButton *> *updated = [NSMutableArray array];
    if (_hoverBlockFoldButton) {
        [updated addObject:_hoverBlockFoldButton];
    }
    if (_hoverBlockCopyButton) {
        [updated addObject:_hoverBlockCopyButton];
    }

    {
        id<VT100ScreenMarkReading> mark = [_delegate textViewSelectedCommandMark];
        DLog(@"mark=%@", mark);
        if (!mark.lineStyle && mark.hasNonEmptyCommand && [iTermAdvancedSettingsModel showButtonsForSelectedCommand]) {
            const NSRange intersectionRange = NSIntersectionRange(self.findOnPageHelper.absLineRange,
                                                                  [self visibleAbsoluteRangeIncludingOffscreenCommandLineIfVisible:NO]);
            if (intersectionRange.length > 0) {
                [updated addObjectsFromArray:[self commandButtonsForMark:mark
                                                                    line:intersectionRange.location - _dataSource.totalScrollbackOverflow + 1
                                                             shouldFloat:YES
                                                                offByOne:NO]];
            } else {
                DLog(@"No intersection between find on page helper's lineRange %@ and the visible absolute range %@",
                     NSStringFromRange(self.findOnPageHelper.absLineRange),
                     NSStringFromRange([self visibleAbsoluteRangeIncludingOffscreenCommandLineIfVisible:NO]));
            }
        }
    }

    NSArray<iTermTerminalButtonPlace *> *places = [self.dataSource buttonsInRange:self.rangeOfVisibleLines];
    __weak __typeof(self) weakSelf = self;
    [places enumerateObjectsUsingBlock:^(iTermTerminalButtonPlace * _Nonnull place, NSUInteger idx, BOOL * _Nonnull stop) {
        NSInteger i = [_buttons indexOfObjectPassingTest:^BOOL(iTermTerminalButton * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            return (obj.id == place.id);
        }];
        if (i == NSNotFound ||
            !VT100GridAbsCoordEquals([self absCoordForButton:_buttons[i]], place.coord) ||
            ![_buttons[i] matchesMark:place.mark]) {
            if (place.mark.copyBlockID) {
                iTermTerminalButton *button = [[[iTermTerminalCopyButton alloc] initWithID:place.id
                                                                                   blockID:place.mark.copyBlockID
                                                                                      mark:place.mark
                                                                                      absY:nil
                                                                                   tooltip:NSLocalizedStringWithDefaultValue(@"PTYTextView.CopyBlockTooltipTitleCase", nil, [NSBundle mainBundle], @"Copy Block to clipboard", @"Tooltip for the button that copies a block to the clipboard")] autorelease];
                NSString *blockID = [[place.mark.copyBlockID copy] autorelease];

                button.action = ^(NSPoint locationInWindow) {
                    [weakSelf copyBlock:blockID
                                absLine:-1
                       screenCoordinate:[weakSelf.window convertPointToScreen:locationInWindow]];
                };
                [updated addObject:button];
            } else if (place.mark.code) {
                iTermTerminalButton *button = [[[iTermTerminalCustomButton alloc] initWithID:place.id
                                                                                        code:place.mark.code
                                                                                        icon:place.mark.icon
                                                                                        mark:place.mark
                                                                                        absY:nil
                                                                                       valid:place.mark.valid] autorelease];
                const int code = place.mark.code;

                button.action = ^(NSPoint locationInWindow) {
                    [weakSelf.delegate textViewSendCustomButtonCode:code];
                };
                [updated addObject:button];
            } else if (place.mark.channelUID) {
                iTermTerminalButton *button = [[[iTermTerminalRevealChannelButton alloc] initWithPlace:place] autorelease];
                NSString *uid = [[place.mark.channelUID copy] autorelease];
                button.action = ^(NSPoint locationInWindow) {
                    [weakSelf revealChannelWithUID:uid];
                };
                [updated addObject:button];
            }
        } else {
            [updated addObject:_buttons[i]];
        }
    }];

    const int height = [self.dataSource height];
    const int firstLine = self.rangeOfVisibleLines.location;
    for (int i = firstLine; i < firstLine + height - 1; i++) {
        const int markLine = i + 1;
        id<VT100ScreenMarkReading> mark = [self.dataSource screenMarkOnLine:markLine];
        if (!mark.lineStyle) {
            continue;
        }
        if (!mark.hasNonEmptyCommand) {
            continue;
        }
        [updated addObjectsFromArray:[self commandButtonsForMark:mark line:markLine shouldFloat:NO offByOne:YES]];
    }

    [_buttons autorelease];
    _buttons = [updated retain];
    return _buttons;
}

- (void)revealChannelWithUID:(NSString *)uid {
    [self.delegate textViewRevealChannelWithUID:uid];
}

- (NSArray<iTermTerminalButton *> *)commandButtonsForMark:(id<VT100ScreenMarkReading>)mark
                                                     line:(int)markLine
                                              shouldFloat:(BOOL)shouldFloat
                                                 offByOne:(BOOL)offByOne
{
    const int width = [self.dataSource width];
    const long long offset = self.dataSource.totalScrollbackOverflow;
    __weak __typeof(self) weakSelf = self;
    NSMutableArray<iTermTerminalButton *> *updated = [NSMutableArray array];
    // Start 3 cells from right edge to leave room for pill padding.
    __block int x = width - 3;

    // Helper block to add a button, reusing cached instance if available.
    void (^addButtonForClass)(Class, void(^)(NSPoint, id<VT100ScreenMarkReading>)) = ^(Class buttonClass, void(^actionBlock)(NSPoint, id<VT100ScreenMarkReading>)){
        iTermTerminalMarkButton *existing = [self cachedTerminalButtonForMark:mark ofClass:buttonClass];
        if (existing) {
            existing.shouldFloat = shouldFloat;
            [updated addObject:existing];
        } else {
            iTermTerminalMarkButton *button = [[[buttonClass alloc] initWithMark:mark dx:(x - width)] autorelease];
            button.shouldFloat = shouldFloat;
            __weak __typeof(mark) weakMark = mark;
            button.action = ^(NSPoint locationInWindow) {
                actionBlock(locationInWindow, weakMark);
            };
            [updated addObject:button];
        }
        x -= 3;
    };

    // Settings button.
    addButtonForClass([iTermTerminalSettingsButton class], ^(NSPoint locationInWindow, id<VT100ScreenMarkReading> weakMark) {
        [weakSelf popCommandSettingsButtonAt:locationInWindow for:weakMark];
    });

    // Copy command button.
    addButtonForClass([iTermTerminalCopyCommandButton class], ^(NSPoint locationInWindow, id<VT100ScreenMarkReading> weakMark) {
        [weakSelf popCommandCopyMenuAt:locationInWindow for:weakMark];
    });

    // Bookmark button.
    addButtonForClass([iTermTerminalBookmarkButton class], ^(NSPoint locationInWindow, id<VT100ScreenMarkReading> weakMark) {
        NSString *command = [weakMark firstLineOfCommand];
        if (command.length) {
            [weakSelf toggleBookmarkForMark:weakMark];
        }
    });

    // Share button.
    addButtonForClass([iTermTerminalShareButton class], ^(NSPoint locationInWindow, id<VT100ScreenMarkReading> weakMark) {
        [weakSelf popShareMenuAt:locationInWindow
                         absLine:(markLine + offset)
                         forMark:weakMark];
    });

    // Command info button.
    const long long absLine = markLine + offset;
    addButtonForClass([iTermCommandInfoButton class], ^(NSPoint locationInWindow, id<VT100ScreenMarkReading> weakMark) {
        if (weakMark) {
            [weakSelf presentCommandInfoForMark:weakMark
                             absoluteLineNumber:absLine
                                           date:[weakMark startDate]
                                          point:locationInWindow
                       fromOffscreenCommandLine:NO];
        }
    });

    // Fold / Unfold button.
    id<iTermFoldMarkReading> fold = [[self.dataSource foldMarksInRange:VT100GridRangeMake(markLine - (offByOne ? 0 : 1), 1)] firstObject];
    if (fold) {
        addButtonForClass([iTermTerminalUnfoldButton class], ^(NSPoint locationInWindow, id<VT100ScreenMarkReading> weakMark) {
            if (weakMark) {
                [weakSelf unfoldMark:fold];
            }
        });
    } else {
        addButtonForClass([iTermTerminalFoldButton class], ^(NSPoint locationInWindow, id<VT100ScreenMarkReading> weakMark) {
            if (weakMark) {
                [weakSelf foldCommandMark:weakMark];
            }
        });
    }

    return updated;
}

- (void)popCommandSettingsButtonAt:(NSPoint)locationInWindow for:(id<VT100ScreenMarkReading>)mark {
    iTermSimpleContextMenu *menu = [[[iTermSimpleContextMenu alloc] init] autorelease];
    __weak __typeof(self) weakSelf = self;
    [menu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"PTYTextView.DisableCommandSelection", nil, [NSBundle mainBundle], @"Disable Command Selection", @"Menu item that disables click-to-select-command") action:^{
        [iTermPreferences setBool:NO forKey:kPreferenceKeyClickToSelectCommand];
        [weakSelf.delegate textViewReloadSelectedCommand];
    }];
    [menu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"PTYTextView.Help", nil, [NSBundle mainBundle], @"Help", @"Menu item that shows help") action:^{
        if (!weakSelf) {
            return;
        }
        NSString *filePath = [[NSBundle bundleForClass:[weakSelf class]] pathForResource:@"CommandSelectionHelp" ofType:@"md"];
        NSError *error = nil;
        NSString *content = [NSString stringWithContentsOfFile:filePath
                                                      encoding:NSUTF8StringEncoding
                                                         error:&error];
        if (content) {
            [weakSelf it_showWarningWithMarkdown:content];
        }
    }];

    [menu showInView:self forEvent:NSApp.currentEvent];
}

- (void)popCommandCopyMenuAt:(NSPoint)locationInWindow for:(id<VT100ScreenMarkReading>)mark {
    if (![[mark retain] autorelease]) {
        return;
    }
    NSString *command = mark.fullCommand;

    iTermSimpleContextMenu *menu = [[[iTermSimpleContextMenu alloc] init] autorelease];
    if (command.length) {
        __weak __typeof(self) weakSelf = self;
        [menu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"PTYTextView.CopyCommand", nil, [NSBundle mainBundle], @"Copy Command", @"Menu item that copies a command") action:^{
            [weakSelf copyString:command];
            [ToastWindowController showToastWithMessage:NSLocalizedStringWithDefaultValue(@"PTYTextView.CommandCopied", nil, [NSBundle mainBundle], @"Command Copied", @"Toast shown after copying a command")
                                               duration:1.5
                                topLeftScreenCoordinate:[weakSelf.window convertPointToScreen:locationInWindow]
                                              pointSize:12];
        }];
        [menu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"PTYTextView.CopyOutput", nil, [NSBundle mainBundle], @"Copy Output", @"Menu item that copies a command's output") action:^{
            iTermRenegablePromise<NSString *> *promise = [self promisedOutputForMark:mark progress:nil];
            [[promise wait] whenFirst:^(NSString * _Nonnull string) {
                [weakSelf copyString:string];
                [ToastWindowController showToastWithMessage:NSLocalizedStringWithDefaultValue(@"PTYTextView.OutputCopied", nil, [NSBundle mainBundle], @"Output Copied", @"Toast shown after copying a command's output")
                                                   duration:1.5
                                    topLeftScreenCoordinate:[weakSelf.window convertPointToScreen:locationInWindow]
                                                  pointSize:12];
            } second:^(NSError * _Nonnull object) {
                DLog(@"%@", object);
            }];
        }];
    }

    [menu showInView:self forEvent:NSApp.currentEvent];
}

- (iTermSelection *)selectionForCommandAndOutputOfMark:(id<VT100ScreenMarkReading>)mark {
    const VT100GridAbsCoordRange absRange = [self.delegate textViewCoordRangeForCommandAndOutputAtMark:mark];
    iTermSelection *selection = [[[iTermSelection alloc] init] autorelease];
    selection.delegate = self;
    [selection beginSelectionAtAbsCoord:absRange.start
                                   mode:kiTermSelectionModeLine
                                 resume:NO
                                 append:NO];
    [selection moveSelectionEndpointTo:absRange.end];
    [selection endLiveSelection];
    return selection;
}

- (iTermRenegablePromise<NSAttributedString *> *)promisedAttributedStringForCommandAndOutputOfMark:(id<VT100ScreenMarkReading>)mark {
    iTermRenegablePromise<NSAttributedString *> *promise =
        [self promisedAttributedStringForSelectedTextCappedAtSize:INT_MAX
                                                minimumLineNumber:0
                                                       timestamps:NO
                                                        selection:[self selectionForCommandAndOutputOfMark:mark]];
    return promise;
}

- (NSURL *)commandURLForMark:(id<VT100ScreenMarkReading>)mark 
                     absLine:(long long)absLine {
    return [iTermCommandURLBuilder urlWithMark:mark absLine:absLine dataSource:self.dataSource];
}

- (void)popShareMenuAt:(NSPoint)locationInWindow 
               absLine:(long long)absLine
               forMark:(id<VT100ScreenMarkReading>)mark {
    if (![[mark retain] autorelease]) {
        return;
    }

    iTermCommandShareMenuProvider *provider =
    [[[iTermCommandShareMenuProvider alloc] initWithMark:mark
                                         promisedContent:[self promisedAttributedStringForCommandAndOutputOfMark:mark]
                                  defaultBackgroundColor:[self defaultBackgroundColor]
                                              commandURL:[self commandURLForMark:mark
                                                                         absLine:absLine]] autorelease];
    [provider popWithLocationInWindow:locationInWindow view:self];
}

- (void)toggleBookmarkForMark:(id<VT100ScreenMarkReading>)mark {
    if (!mark) {
        return;
    }
    if (mark.name) {
        [self.delegate textViewRemoveBookmarkForMark:mark];
    } else {
        [iTermBookmarkDialogViewController showInWindow:self.window
                                         withCompletion:^(NSString * _Nonnull name) {
            [self.delegate textViewSaveScrollPositionForMark:mark withName:name];
        }];
    }
}

- (iTermTerminalMarkButton *)cachedTerminalButtonForMark:(id<VT100ScreenMarkReading>)mark
                                                 ofClass:(Class)desiredClass {
    return [iTermTerminalMarkButton castFrom:[_buttons it_objectPassingTest:^BOOL(iTermTerminalButton *genericButton, NSUInteger index, BOOL *stop) {
        iTermTerminalMarkButton *button = [iTermTerminalMarkButton castFrom:genericButton];
        if (!button) {
            return NO;
        }
        if (![button isKindOfClass:desiredClass]) {
            return NO;
        }
        return button.screenMark == mark || [button.screenMark.guid isEqualToString:mark.guid];
    }]];
}

- (void)copyBlock:(NSString *)block absLine:(long long)absLine screenCoordinate:(NSPoint)screenCoordinate {
    if ([self copyBlock:block includingAbsLine:absLine]) {
        [ToastWindowController showToastWithMessage:NSLocalizedStringWithDefaultValue(@"PTYTextView.Copied", nil, [NSBundle mainBundle], @"Copied", @"Toast shown after copying text")
                                           duration:1
                            topLeftScreenCoordinate:screenCoordinate
                                          pointSize:12];
    }
}

- (void)unfoldBlock:(NSString *)blockID {
    const VT100GridCoordRange range = [self.dataSource rangeOfBlockWithID:blockID];
    if (range.start.x < 0){
        RLog(@"Failed to find block %@", blockID);
        return;
    }
    const long long offset = [self.dataSource totalScrollbackOverflow];
    [self unfoldAbsoluteLineRange:NSMakeRange(range.start.y + offset,
                                              range.end.y - range.start.y + 1)];
    [self didFoldOrUnfold];
}

- (void)foldBlock:(NSString *)blockID {
    const VT100GridCoordRange range = [self.dataSource rangeOfBlockWithID:blockID];
    if (range.start.x < 0 || range.start.y == range.end.y) {
        RLog(@"Failed to fold block %@. range=%@", blockID, VT100GridCoordRangeDescription(range));
        return;
    }
    const long long offset = [self.dataSource totalScrollbackOverflow];
    [self foldRange:NSMakeRange(range.start.y + offset,
                                range.end.y - range.start.y + 1)];
    [self didFoldOrUnfold];
}

- (void)didFoldOrUnfold {
    [self.delegate textViewReloadSelectedCommand];
    [self.selection clearSelection];
}

- (void)softAlternateScreenModeDidChangeTo:(BOOL)enabled {
    [_mouseHandler softAlternateScreenModeDidChangeTo:enabled];
}

- (void)updateButtonHover:(NSPoint)locationInWindow pressed:(BOOL)pressed {
    NSPoint point = [self convertPoint:locationInWindow fromView:nil];
    DLog(@"updateHover location=%@ pressed=%@", NSStringFromPoint(locationInWindow), @(pressed));
    BOOL changed = NO;
    // Find which button the mouse is over (including pill container areas)
    iTermTerminalButton *buttonUnderMouse = nil;
    for (iTermTerminalButton *button in self.terminalButtons) {
        if (NSPointInRect(point, button.desiredFrame)) {
            buttonUnderMouse = button;
            break;
        }
    }
    if (!buttonUnderMouse) {
        buttonUnderMouse = [self buttonInPillContainerAtPoint:point];
    }

    for (iTermTerminalButton *button in self.terminalButtons) {
        if (button == buttonUnderMouse) {
            DLog(@"mouse is over %@", button);
            // Mouse over button
            if (pressed) {
                changed = [button mouseDownInside] || changed;
            } else if (button.pressed) {
                DLog(@"button was pressed");
                [button mouseUpWithLocationInWindow:locationInWindow];
                changed = YES;
            }
        } else {
            // Mouse not over button
            if (pressed) {
                changed = [button mouseDownOutside] || changed;
            } else if (button.pressed) {
                DLog(@"button was pressed");
                [button mouseUpWithLocationInWindow:locationInWindow];
                changed = YES;
            }
        }
    }
    if ([self updateSuppressedTopRightIndicatorsForMouseAt:point overButton:(buttonUnderMouse != nil)]) {
        changed = YES;
    }
    if (changed) {
        [self requestDelegateRedraw];
    }
}

// Computes the set of top-right indicators that should be hidden because the
// mouse is currently both inside a button and inside the indicator’s drawn
// rectangle. Updates the indicators helper and returns YES if the set changed.
- (BOOL)updateSuppressedTopRightIndicatorsForMouseAt:(NSPoint)point overButton:(BOOL)overButton {
    NSSet<NSString *> *suppressed;
    if (overButton) {
        // indicatorFrame is in view coordinates (it's the visibleRect), and
        // `point` was just produced by convertPoint:fromView:nil, so the two
        // are directly comparable. The virtualOffset adjustment is only needed
        // when drawing through a graphics context that has the offset baked in.
        suppressed = [_indicatorsHelper topRightIndicatorIdentifiersAtPoint:point
                                                                    inFrame:_drawingHelper.indicatorFrame];
    } else {
        suppressed = [NSSet set];
    }
    NSSet<NSString *> *previous = _indicatorsHelper.suppressedTopRightIdentifiers ?: [NSSet set];
    if ([previous isEqualToSet:suppressed]) {
        return NO;
    }
    _indicatorsHelper.suppressedTopRightIdentifiers = suppressed;
    return YES;
}

#pragma mark - Accessibility

// See WebCore's FrameSelectionMac.mm for the inspiration.
- (CGRect)accessibilityConvertScreenRect:(CGRect)bounds {
    NSArray *screens = [NSScreen screens];
    if ([screens count]) {
        CGFloat screenHeight = NSHeight([(NSScreen *)[screens objectAtIndex:0] frame]);
        NSRect rect = bounds;
        rect.origin.y = (screenHeight - (bounds.origin.y + bounds.size.height));
        AccLog(@"accessibilityConvertScreenRect:%@ -> %@", NSStringFromRect(bounds), NSStringFromRect(rect));
        return rect;
    }
    AccLog(@"accessibilityConvertScreenRect:%@ -> %@ [fail]", NSStringFromRect(bounds), NSStringFromRect(CGRectZero));
    return CGRectZero;
}

// These two are needed to make "Enable Full Keyboard Access" able to send spaces. Issue 10023.
- (void)setAccessibilityContents:(NSArray *)accessibilityContents {
    AccLog(@"setAccessibilityContents::%@", accessibilityContents);
}

- (void)setAccessibilityValue:(id)accessibilityValue {
    AccLog(@"setAccessibilityValue:%@", accessibilityValue);
}

- (BOOL)isAccessibilityElement {
    return YES;
}

// Match Terminal.app's text-area accessibility surface while VoiceOver runs: Terminal
// exposes neither AXDocument nor a settable AXValue. Advertising them (AXValue is
// settable only because of the no-op setter kept for Full Keyboard Access, Issue
// 10023) makes VoiceOver treat the terminal as more than a plain text area and wedges
// QuickNav when the user interacts with it. The gate keeps Full Keyboard Access
// working while VoiceOver is off; when both run at once, hiding AXValue wins because
// QuickNav breaks otherwise. The sibling setAccessibilityContents: needs no gate:
// AXContents is not advertised at all (it has no getter).
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
    // Check the selector first: this method runs for every accessibility attribute
    // operation, and isVoiceOverEnabled is a preferences lookup, not an ivar read.
    if ((selector == @selector(accessibilityDocument) ||
         selector == @selector(setAccessibilityValue:)) &&
        [[NSWorkspace sharedWorkspace] isVoiceOverEnabled]) {
        return NO;
    }
    return [super isAccessibilitySelectorAllowed:selector];
}

- (NSInteger)accessibilityLineForIndex:(NSInteger)index {
    const NSInteger line = [_accessibilityHelper lineForIndex:index];
    AccLog(@"accessibilityLineForIndex:%@ -> %@", @(index), @(line));
    return line;
}

static NSString *iTermStringFromRange(NSRange range) {
    if (range.location == NSNotFound) {
        return [NSString stringWithFormat:@"[NSNotFound, length %@]", @(range.length)];
    }
    if (range.length == 0) {
        return [NSString stringWithFormat:@"[Empty range at %@]", @(range.location)];
    }
    return [NSString stringWithFormat:@"[%@…%@]", @(range.location), @(NSMaxRange(range) - 1)];
}

- (NSRange)accessibilityRangeForLine:(NSInteger)line {
    const NSRange range = [_accessibilityHelper rangeForLine:line];
    AccLog(@"accessibilityRangeForLine:%@ -> %@", @(line), iTermStringFromRange(range));
    return range;
}

- (NSString *)accessibilityStringForRange:(NSRange)range {
    NSString *const string = [_accessibilityHelper stringForRange:range];
    AccLog(@"accessibilityStringForRange:%@ -> “%@”", iTermStringFromRange(range), [string it_sanitized]);
    return string;
}

- (NSRange)accessibilityRangeForPosition:(NSPoint)point {
    const NSRange range = [_accessibilityHelper rangeForPosition:point];
    AccLog(@"accessibilityRangeForPosition:%@ -> %@", NSStringFromPoint(point), iTermStringFromRange(range));
    return range;
}

- (NSRange)accessibilityRangeForIndex:(NSInteger)index {
    const NSRange range = [_accessibilityHelper rangeOfIndex:index];
    AccLog(@"accessibilityRangeForIndex:%@ -> %@", @(index), iTermStringFromRange(range));
    return range;
}

- (NSRect)accessibilityFrameForRange:(NSRange)range {
    const NSRect frame = [_accessibilityHelper boundsForRange:range];
    AccLog(@"accessibilityFrameForRange:%@ -> %@", iTermStringFromRange(range), NSStringFromRect(frame));
    return frame;
}

- (NSAttributedString *)accessibilityAttributedStringForRange:(NSRange)range {
    NSAttributedString *string = [_accessibilityHelper attributedStringForRange:range];
    AccLog(@"accessibilityAttributedStringForRange:%@ -> “%@”", iTermStringFromRange(range), string.string.it_sanitized);
    return string;
}

- (NSAccessibilityRole)accessibilityRole {
    const NSAccessibilityRole role = [_accessibilityHelper role];
    AccLog(@"accessibilityRole -> %@", role);
    return role;
}

- (NSString *)accessibilityRoleDescription {
    NSString *const description = [_accessibilityHelper roleDescription];
    AccLog(@"accessibilityRoleDescription -> %@", description);
    return description;
}

- (NSString *)accessibilityHelp {
    NSString *help = [_accessibilityHelper help];
    AccLog(@"accessibilityHelp -> %@", help);
    return help;
}

- (BOOL)isAccessibilityFocused {
    const BOOL focused = [_accessibilityHelper focused];
    AccLog(@"isAccessibilityFocused -> %@", @(focused));
    return focused;
}

- (NSString *)accessibilityLabel {
    NSString *const label = [_accessibilityHelper label];
    AccLog(@"accessibilityLabel -> %@", label);
    return label;
}

- (id)accessibilityValue {
    NSString *value = [_accessibilityHelper allText];
    AccLog(@"accessibilityValue -> %@", value.it_sanitized);
    return value;
}

- (NSInteger)accessibilityNumberOfCharacters {
    const NSInteger number = [_accessibilityHelper numberOfCharacters];
    AccLog(@"accessibilityNumberOfCharacters -> %@", @(number));
    return number;
}

- (NSString *)accessibilitySelectedText {
    NSString *selected = [_accessibilityHelper selectedText];
    AccLog(@"accessibilitySelectedText -> %@", selected.it_sanitized);
    return selected;
}

- (NSRange)accessibilitySelectedTextRange {
    const NSRange range = [_accessibilityHelper selectedTextRange];
    AccLog(@"accessibilitySelectedTextRange -> %@", iTermStringFromRange(range));
    return range;
}

- (NSArray<NSValue *> *)accessibilitySelectedTextRanges {
    NSArray<NSValue *> *ranges = [_accessibilityHelper selectedTextRanges];
    AccLog(@"accessibilitySelectedTextRanges -> %@", [[ranges mapWithBlock:^id(NSValue *anObject) {
        return iTermStringFromRange([anObject rangeValue]);
    }] componentsJoinedByString:@", "]);
    return ranges;
}

- (NSInteger)accessibilityInsertionPointLineNumber {
    const NSInteger line = [_accessibilityHelper insertionPointLineNumber];
    AccLog(@"accessibilityInsertionPointLineNumber -> %@", @(line));
    return line;
}

- (NSRange)accessibilityVisibleCharacterRange {
    const NSRange range = [_accessibilityHelper visibleCharacterRange];
    AccLog(@"accessibilityVisibleCharacterRange -> %@", iTermStringFromRange(range));
    return range;
}

- (NSString *)accessibilityDocument {
    NSString *const doc = [[_accessibilityHelper currentDocumentURL] absoluteString];
    AccLog(@"accessibilityDocument -> %@", doc);
    return doc;
}

- (void)setAccessibilitySelectedTextRange:(NSRange)accessibilitySelectedTextRange {
    AccLog(@"setAccessibilitySelectedTextRange:%@", iTermStringFromRange(accessibilitySelectedTextRange));
    [_accessibilityHelper setSelectedTextRange:accessibilitySelectedTextRange];
}

#pragma mark - Accessibility Helper Delegate

- (int)accessibilityHelperAccessibilityLineNumberForLineNumber:(int)actualLineNumber {
    int numberOfLines = [_dataSource numberOfLines];
    int offset = MAX(0, numberOfLines - [iTermAdvancedSettingsModel numberOfLinesForAccessibility]);
    return actualLineNumber - offset;
}

- (int)accessibilityHelperLineNumberForAccessibilityLineNumber:(int)accessibilityLineNumber {
    int numberOfLines = [_dataSource numberOfLines];
    int offset = MAX(0, numberOfLines - [iTermAdvancedSettingsModel numberOfLinesForAccessibility]);
    return accessibilityLineNumber + offset;
}

+ (int)accessibilityLogicalXForVisualX:(int)visualX
                              bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    return [iTermBidiDisplayInfo logicalColumnForVisualColumn:visualX info:bidiInfo];
}

// WARNING! accessibilityScreenPosition is idiotic: y=0 is the top of the main screen and it increases going down.
- (VT100GridCoord)accessibilityHelperCoordForPoint:(NSPoint)accessibilityScreenPosition {
    const NSPoint locationInTextView = [self viewPointFromAccessibilityScreenPoint:accessibilityScreenPosition];
    NSRect visibleRect = [[self enclosingScrollView] documentVisibleRect];
    const int y = locationInTextView.y / _lineHeight;
    const int visualX = [iTermColumnGeometry columnForX:locationInTextView.x - [iTermPreferences sideMargins] - visibleRect.origin.x
                                               geometry:[self columnGeometryForLine:y]
                                              cellWidth:_charWidth
                                   nextNeighborFraction:0];
    // The point yields a VISUAL column; the accessibility text model is logical.
    const int x = [PTYTextView accessibilityLogicalXForVisualX:visualX
                                                      bidiInfo:[_dataSource bidiInfoForLine:y]];
    return VT100GridCoordMake(x, [self accessibilityHelperAccessibilityLineNumberForLineNumber:y]);
}

+ (VT100GridRange)accessibilityVisualColumnSpanForLogicalStartX:(int)startX
                                                           endX:(int)endX
                                                       bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    return [iTermBidiDisplayInfo visualColumnSpanForLogicalStartX:startX endX:endX info:bidiInfo];
}

- (NSRect)accessibilityHelperFrameForCoordRange:(VT100GridCoordRange)coordRange {
    coordRange.start.y = [self accessibilityHelperLineNumberForAccessibilityLineNumber:coordRange.start.y];
    coordRange.end.y = [self accessibilityHelperLineNumberForAccessibilityLineNumber:coordRange.end.y];
    // coordRange.x is LOGICAL; the frame is drawn at VISUAL columns. Convert the
    // single-line case to its bounding visual span. Multi-line ranges are left in
    // LOGICAL columns (raw start column and logical width) as a known limitation:
    // a two-point rect can't bound bidi-reordered cells across lines, so on an RTL
    // first line the rect's left edge sits at the mirror-image column. This matches
    // the pre-refactor behavior and the Companion currentSelectionRange multi-line
    // branch, which is best-effort for the same reason.
    int startX = coordRange.start.x;
    int spanWidth = coordRange.end.x - coordRange.start.x;
    if (coordRange.start.y == coordRange.end.y) {
        const VT100GridRange visualSpan =
            [PTYTextView accessibilityVisualColumnSpanForLogicalStartX:coordRange.start.x
                                                                  endX:coordRange.end.x
                                                              bidiInfo:[_dataSource bidiInfoForLine:coordRange.start.y]];
        startX = visualSpan.location;
        spanWidth = visualSpan.length;
    }
    // A row laid out at natural width has no bidi info, so its columns are already visual.
    iTermColumnGeometry *geometry = [self columnGeometryForLine:coordRange.start.y];
    const CGFloat left = [iTermColumnGeometry xForColumn:startX geometry:geometry cellWidth:_charWidth];
    const CGFloat spanPoints = (coordRange.start.y == coordRange.end.y ?
                                [iTermColumnGeometry widthOfColumns:startX count:spanWidth geometry:geometry cellWidth:_charWidth] :
                                spanWidth * _charWidth);
    NSRect result = NSMakeRect(MAX(0, floor(left + [iTermPreferences sideMargins])),
                               MAX(0, coordRange.start.y * _lineHeight),
                               MAX(0, spanPoints),
                               MAX(0, (coordRange.end.y - coordRange.start.y + 1) * _lineHeight));
    result = [self convertRect:result toView:nil];
    result = [self.window convertRectToScreen:result];
    return result;
}

- (VT100GridCoord)accessibilityHelperCursorCoord {
    int y = [_dataSource numberOfLines] - [_dataSource height] + [_dataSource cursorY] - 1;
    return VT100GridCoordMake([_dataSource cursorX] - 1,
                              [self accessibilityHelperAccessibilityLineNumberForLineNumber:y]);
}

- (void)accessibilityHelperSetSelectedRange:(VT100GridCoordRange)coordRange {
    AccLog(@"accessibilityHelperSetSelectedRange:%@", VT100GridCoordRangeDescription(coordRange));
    coordRange.start.y =
        [self accessibilityHelperLineNumberForAccessibilityLineNumber:coordRange.start.y];
    coordRange.end.y =
        [self accessibilityHelperLineNumberForAccessibilityLineNumber:coordRange.end.y];
    // coordRange is LOGICAL. Commit it as a logical selection rather than driving
    // a character-mode live selection, which with bidi on would treat these as
    // visual columns and mis-select on right-to-left lines.
    const long long overflow = _dataSource.totalScrollbackOverflow;
    const VT100GridAbsCoord absStart = VT100GridAbsCoordFromCoord(coordRange.start, overflow);
    const VT100GridAbsCoord absEnd = VT100GridAbsCoordFromCoord(coordRange.end, overflow);
    [_selection setSelectedLogicalRange:VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(absStart.x, absStart.y, absEnd.x, absEnd.y), 0, 0)
                                   mode:kiTermSelectionModeCharacter];
    _hasAccessibilitySelectedRange = _selection.hasSelection;
    _accessibilitySelectedRange = _selection.logicalSubSelections.lastObject.absRange.coordRange;
}

- (VT100GridCoordRange)accessibilityRangeOfCursor {
    VT100GridCoord coord = [self accessibilityHelperCursorCoord];
    return VT100GridCoordRangeMake(coord.x, coord.y, coord.x, coord.y);
}

- (VT100GridCoordRange)accessibilityHelperSelectedRange {
    // logicalSubSelections (not allSubSelections) so VoiceOver reads logical columns
    // during an in-progress bidi character drag. Otherwise the raw visual live range
    // is returned as logical and accessibilityHelperFrameForCoordRange maps it
    // logical->visual a second time, landing the focus rect on the mirror cells.
    iTermSubSelection *sub = _selection.logicalSubSelections.lastObject;

    if (!sub) {
        return [self accessibilityRangeOfCursor];
    }
    __block VT100GridCoordRange coordRange = [self accessibilityRangeOfCursor];
    [self withRelativeCoordRange:sub.absRange.coordRange block:^(VT100GridCoordRange initialCoordRange) {
        coordRange = initialCoordRange;
        coordRange.start.y = MAX(0, [self accessibilityHelperAccessibilityLineNumberForLineNumber:coordRange.start.y]);
        coordRange.end.y = MAX(0, [self accessibilityHelperAccessibilityLineNumberForLineNumber:coordRange.end.y]);
    }];
    return coordRange;
}

- (NSString *)accessibilityHelperSelectedText {
    return [self selectedTextWithStyle:iTermCopyTextStylePlainText
                          cappedAtSize:0
                     minimumLineNumber:[self accessibilityHelperLineNumberForAccessibilityLineNumber:0]
                            timestamps:NO
                             selection:self.selection];
}

- (NSURL *)accessibilityHelperCurrentDocumentURL {
    return [_delegate textViewCurrentLocation];
}

- (const screen_char_t *)accessibilityHelperLineAtIndex:(int)accessibilityIndex continuation:(screen_char_t *)continuation {
    ScreenCharArray *sca = [_dataSource screenCharArrayForLine:[self accessibilityHelperLineNumberForAccessibilityLineNumber:accessibilityIndex]];
    if (continuation) {
        *continuation = sca.continuation;
    }
    return sca.line;
}

- (int)accessibilityHelperWidth {
    return [_dataSource width];
}

- (int)accessibilityHelperNumberOfLines {
    return MIN([iTermAdvancedSettingsModel numberOfLinesForAccessibility],
               [_dataSource numberOfLines]);
}

#pragma mark - iTermKeyboardHandlerDelegate

- (BOOL)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    shouldHandleKeyDown:(NSEvent *)event {
    if (![_delegate textViewShouldAcceptKeyDownEvent:event]) {
        return NO;
    }
    if (!_selection.live && [iTermAdvancedSettingsModel typingClearsSelection]) {
        // Remove selection when you type, unless the selection is live because it's handy to be
        // able to scroll up, click, hit a key, and then drag to select to (near) the end. See
        // issue 3340.
        [self deselect];
    }
    // Generally, find-on-page continues from the last result. If you press a
    // key then it starts searching from the bottom again.
    [_findOnPageHelper resetFindCursor];

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        iTermApplicationDelegate *appDelegate = [iTermApplication.sharedApplication delegate];
        [appDelegate userDidInteractWithASession];
    });
    if ([_delegate isPasting] && ![_delegate pasteKeystrokePassthroughEnabled]) {
        [_delegate queueKeyDown:event];
        return NO;
    }
    if ([_delegate textViewDelegateHandlesAllKeystrokes]) {
        DLog(@"PTYTextView keyDown: in instant replay, send to delegate");
        // Delegate has special handling for this case.
        [_delegate keyDown:event];
        return NO;
    }

    return YES;
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
            loadContext:(iTermKeyboardHandlerContext *)context
               forEvent:(NSEvent *)event {
    context->hasActionableKeyMapping = [_delegate hasActionableKeyMappingForEvent:event];
    context->hasBypassKeyMapping = [_delegate keyMapsToBypassActionForEvent:event];
    context->leftOptionKey = [_delegate optionKey];
    context->rightOptionKey = [_delegate rightOptionKey];
    context->autorepeatMode = [_dataSource terminalAutorepeatMode];
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
     interpretKeyEvents:(NSArray<NSEvent *> *)events {
    [self interpretKeyEvents:events];
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
  sendEventToController:(NSEvent *)event {
    [self.delegate keyDown:event];
}

- (NSRange)keyboardHandlerMarkedTextRange:(iTermKeyboardHandler *)keyboardhandler {
    return _drawingHelper.inputMethodMarkedRange;
}

- (BOOL)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    sendTmuxControlModeKeyEvent:(NSEvent *)event {
    return [self.delegate textViewSendTmuxControlModeKeyEvent:event];
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
             insertText:(NSString *)aString {
    _hasAccessibilitySelectedRange = NO;
    if ([self hasMarkedText]) {
        DLog(@"insertText: clear marked text");
        [self invalidateInputMethodEditorRect];
        _drawingHelper.inputMethodMarkedRange = NSMakeRange(0, 0);
        _drawingHelper.markedText = nil;
        _drawingHelper.numberOfIMELines = 0;
        _lastInvalidatedIMERect = NSZeroRect;
    }

    if (![_selection hasSelection]) {
        [self resetFindCursor];
    }

    if (![self hasMarkedText] &&
        keyboardhandler.performsTextReplacement) {
        [self.delegate textViewPerformTextReplacement];
    }
    if ([aString length] > 0) {
        if ([_delegate respondsToSelector:@selector(insertText:)]) {
            [_delegate insertText:aString];
        } else {
            [super insertText:aString];
        }
    }

    if ([self hasMarkedText]) {
        // In case imeOffset changed, the frame height must adjust.
        [_delegate refresh];
    }
}

- (NSInteger)keyboardHandlerWindowNumber:(iTermKeyboardHandler *)keyboardhandler {
    return self.window.windowNumber;
}

- (BOOL)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    shouldInsertTextReplacingSelectedCharacters:(NSInteger *)count {
    *count = 0;
    const BOOL hasAccessibilitySelectedRange = _hasAccessibilitySelectedRange;
    _hasAccessibilitySelectedRange = NO;
    const BOOL hasSelection = (_selection.hasSelection && _selection.logicalSubSelections.count == 1);
    const VT100GridAbsCoordRange selection = hasSelection ? _selection.logicalSubSelections.firstObject.absRange.coordRange : VT100GridAbsCoordRangeMake(0, 0, 0, 0);
    const long long offset = _dataSource.totalScrollbackOverflow + _dataSource.numberOfScrollbackLines;
    const VT100GridAbsCoord cursor = VT100GridAbsCoordMake(_dataSource.cursorX - 1, _dataSource.cursorY - 1 + offset);
    const iTermAccessibilitySelectionReplacementDecision decision =
        [iTermAccessibilitySelectionReplacement decisionWithAccessibilityRange:_accessibilitySelectedRange
                                                         hasAccessibilityRange:hasAccessibilitySelectedRange
                                                                     selection:selection
                                                                  hasSelection:hasSelection
                                                                        cursor:cursor
                                                       softAlternateScreenMode:_dataSource.terminalSoftAlternateScreenMode];
    switch (decision) {
        case iTermAccessibilitySelectionReplacementDecisionInsertNormally:
            return YES;
        case iTermAccessibilitySelectionReplacementDecisionDrop:
            DLog(@"Can't replace accessibility selection %@ with cursor at %@",
                 VT100GridAbsCoordRangeDescription(selection), VT100GridAbsCoordDescription(cursor));
            return NO;
        case iTermAccessibilitySelectionReplacementDecisionReplace: {
            // Read the selected cells directly. -selectedText is the copy path, which can trim
            // whitespace and would undercount.
            NSString *selectedText = [self screenTextInNSRange:[self nsRangeForAbsCoordRange:selection]];
            *count = [selectedText numberOfComposedCharacters];
            DLog(@"Replace accessibility selection %@ of %@ characters",
                 VT100GridAbsCoordRangeDescription(selection), @(*count));
            [_selection clearSelection];
            return YES;
        }
    }
    return YES;
}

- (NSInteger)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    numberOfCharactersToReplaceInRange:(NSRange)range {
    const NSRange cursorRange = [self nsrangeOfCursor];
    DLog(@"cursor range=%@ range=%@", @(NSMaxRange(cursorRange)), NSStringFromRange(range));
    // Limitation: these ranges are in cells, but the text input system computes ranges from
    // offsets into the strings returned by -attributedSubstringForProposedRange:actualRange:,
    // which are in UTF-16 code units. If a double-width character precedes the cursor in the text
    // it read, its range ends short of the cursor and we don't backspace.
    if (NSMaxRange(range) != NSMaxRange(cursorRange)) {
        return 0;
    }
    if (_dataSource.terminalSoftAlternateScreenMode &&
        ![iTermAdvancedSettingsModel experimentalKeyHandling] &&
        ![iTermAdvancedSettingsModel enableCharacterAccentMenu]) {
        // A full-screen app may not treat backspaces as deleting text. Backspace only for the
        // accent menu (and experimental key handling), where the replaced character was just
        // typed, as before this path sent backspaces in every mode.
        DLog(@"In soft alternate screen mode; not backspacing");
        return 0;
    }
    // The range's length is in UTF-16 code units of the text before the cursor. Count the
    // characters it covers, since the shell deletes one character per backspace. A cell holds at
    // least one UTF-16 code unit, except the right half of a double-width character, so twice
    // that many cells is always enough. The text may span rows if it wraps.
    const NSUInteger cursorLocation = NSMaxRange(cursorRange);
    const NSUInteger cells = MIN(cursorLocation, range.length * 2);
    NSString *textBeforeCursor = [self screenTextInNSRange:NSMakeRange(cursorLocation - cells, cells)] ?: @"";
    return [iTermReplacedTextCounter numberOfCharactersInLastUTF16Units:range.length
                                                                 ofText:textBeforeCursor];
}

#pragma mark - iTermBadgeLabelDelegate

- (NSSize)badgeLabelSizeFraction {
    return [self.delegate badgeLabelSizeFraction];
}

- (NSFont *)badgeLabelFontOfSize:(CGFloat)pointSize {
    return [self.delegate badgeLabelFontOfSize:pointSize];
}

#pragma mark - iTermSpecialHandlerForAPIKeyDownNotifications

- (void)handleSpecialKeyDown:(NSEvent *)event {
    [self.delegate textViewhandleSpecialKeyDown:event];
}

- (void)setBlinkingCursor:(BOOL)blinkingCursor {
    _blinkingCursor = blinkingCursor;
    DLog(@"%@", [NSThread callStackSymbols]);
}

- (void)setCursorShadow:(BOOL)cursorShadow {
    _drawingHelper.cursorShadow = cursorShadow;
}

- (void)setCursorSmoothBlink:(BOOL)cursorSmoothBlink {
    _drawingHelper.cursorSmoothBlink = cursorSmoothBlink;
}

- (BOOL)cursorSmoothBlink {
    return _drawingHelper.cursorSmoothBlink;
}

- (void)setCursorBlinkFadeInDuration:(NSTimeInterval)duration {
    _drawingHelper.cursorBlinkFadeInDuration = duration;
}

- (NSTimeInterval)cursorBlinkFadeInDuration {
    return _drawingHelper.cursorBlinkFadeInDuration;
}

- (void)setCursorBlinkFadeOutDuration:(NSTimeInterval)duration {
    _drawingHelper.cursorBlinkFadeOutDuration = duration;
}

- (NSTimeInterval)cursorBlinkFadeOutDuration {
    return _drawingHelper.cursorBlinkFadeOutDuration;
}

- (void)setCursorBlinkFadeInCurve:(NSInteger)curve {
    _drawingHelper.cursorBlinkFadeInCurve = curve;
}

- (NSInteger)cursorBlinkFadeInCurve {
    return _drawingHelper.cursorBlinkFadeInCurve;
}

- (void)setCursorBlinkFadeOutCurve:(NSInteger)curve {
    _drawingHelper.cursorBlinkFadeOutCurve = curve;
}

- (NSInteger)cursorBlinkFadeOutCurve {
    return _drawingHelper.cursorBlinkFadeOutCurve;
}

- (void)setCursorBlinkVisibleDwell:(NSTimeInterval)dwell {
    _drawingHelper.cursorBlinkVisibleDwell = dwell;
}

- (NSTimeInterval)cursorBlinkVisibleDwell {
    return _drawingHelper.cursorBlinkVisibleDwell;
}

- (void)setCursorBlinkHiddenDwell:(NSTimeInterval)dwell {
    _drawingHelper.cursorBlinkHiddenDwell = dwell;
}

- (NSTimeInterval)cursorBlinkHiddenDwell {
    return _drawingHelper.cursorBlinkHiddenDwell;
}

- (void)setHideCursorWhenUnfocused:(BOOL)hideCursorWhenUnfocused {
    _drawingHelper.hideCursorWhenUnfocused = hideCursorWhenUnfocused;
}

- (BOOL)hideCursorWhenUnfocused {
    return _drawingHelper.hideCursorWhenUnfocused;
}

- (BOOL)cursorShadow {
    return _drawingHelper.cursorShadow;
}

#pragma mark - PTYNoteViewControllerDelegate

- (void)noteDidRequestRemoval:(PTYNoteViewController *)note {
    const iTermWarningSelection selection = [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"PTYTextView.ReallyRemoveAnnotation", nil, [NSBundle mainBundle], @"Really remove annotation?", @"Confirmation title shown before removing an annotation")
                                                                       actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                                                                     accessory:nil
                                                                    identifier:@"NoSyncConfirmRemoveAnnotation"
                                                                   silenceable:kiTermWarningTypePermanentlySilenceable
                                                                       heading:NSLocalizedStringWithDefaultValue(@"PTYTextView.Confirm", nil, [NSBundle mainBundle], @"Confirm", @"Heading for a confirmation dialog")
                                                                        window:self.window];
    if (selection == kiTermWarningSelection1) {
        return;
    }
    [self.dataSource removeAnnotation:note.annotation];
    [self removeNote:note];
    [self.window makeFirstResponder:self];
}

// This removes the view controller and view. It assumes the PTYAnnotation was already removed from the datasource.
- (void)removeNote:(PTYNoteViewController *)note {
    [note.view removeFromSuperview];
    [_notes removeObject:note];
    [self updateAlphaValue];
}

- (void)noteDidEndEditing:(PTYNoteViewController *)note {
    [self.window makeFirstResponder:self];
}

- (void)noteVisibilityDidChange:(PTYNoteViewController *)note {
    if (!note.isNoteHidden) {
        [self setAlphaValue:1];
        return;
    }
    [self updateAlphaValue];
}

- (void)noteWillBeRemoved:(PTYNoteViewController *)note {
    [self removeNote:note];
}

- (void)note:(PTYNoteViewController *)note setAnnotation:(id<PTYAnnotationReading>)annotation stringValue:(NSString *)stringValue {
    [_dataSource setStringValueOfAnnotation:annotation to:stringValue];
}

- (BOOL)shouldBeAlphaedOut {
    return ([self allAnnotationsAreHidden] &&
            !self.hasPortholes &&
            self.contentNavigationShortcuts.count == 0);
}
- (void)updateAlphaValue {
    if ([self shouldBeAlphaedOut]) {
        [self setAlphaValue:0.0];
    } else {
        [self setAlphaValue:1.0];
    }
}

- (BOOL)allAnnotationsAreHidden {
    return [_notes allWithBlock:^BOOL(PTYNoteViewController *note) {
        return note.isNoteHidden;
    }];
}

- (VT100GridCoordRange)rangeOfBlockIncludingLine:(long long)absLine
                          blockID:(NSString *)block {
    int start;
    const long long offset = self.dataSource.totalScrollbackOverflow;
    if (absLine < offset) {
        start = 0;
        if (![[self blockIDsOnLine:start] containsObject:block]) {
            DLog(@"Start line is not the same block");
            return VT100GridCoordRangeMake(-1, -1, -1, -1);
        }
    } else {
        start = absLine - offset;
    }
    
    while (start - 1 >= 0 && [[self blockIDsOnLine:start - 1] containsObject:block]) {
        start -= 1;
    }
    int end = start;
    const int count = [self.dataSource numberOfLines];
    while (end + 1 < count && [[self blockIDsOnLine:end + 1] containsObject:block]) {
        end += 1;
    }
    
    return VT100GridCoordRangeMake(0,
                                     start,
                                     self.dataSource.width,
                                     end);
}

- (BOOL)copyBlock:(NSString *)block includingAbsLine:(long long)absLine {
    if (absLine < 0) {
        const VT100GridCoordRange range = [self.dataSource rangeOfBlockWithID:block];
        if (range.start.x < 0) {
            return NO;
        }
        return [self copyTextInRange:range];
    }
    const VT100GridCoordRange range = [self rangeOfBlockIncludingLine:absLine blockID:block];
    if (range.start.x < 0) {
        return NO;
    }
    return [self copyTextInRange:range];
}

- (BOOL)copyTextInRange:(VT100GridCoordRange)range {
    NSString *string = [self stringForPortholeInRange:range];
    if (!string) {
        iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
        const VT100GridWindowedRange windowedRange = VT100GridWindowedRangeMake(range, 0, 0);
        string = [extractor contentInRange:windowedRange
                         attributeProvider:nil
                                nullPolicy:kiTermTextExtractorNullPolicyMidlineAsSpaceIgnoreTerminal
                                       pad:NO
                        includeLastNewline:YES
                    trimTrailingWhitespace:YES
                              cappedAtSize:-1
                              truncateTail:YES
                         continuationChars:nil
                                    coords:nil
                         deduplicateDECDHL:YES];
    }
    if (string.length > 0) {
        [self copyString:string];
        return YES;
    }
    return NO;
}

- (NSArray<NSString *> *)blockIDsOnLine:(int)line {
    return [[self blockIDListForLine:line] componentsSeparatedByString:iTermExternalAttributeBlockIDDelimiter];
}

- (NSString *)blockIDListForLine:(int)line {
    id<iTermExternalAttributeIndexReading> eaIndex = [_dataSource externalAttributeIndexForLine:line];
    if (!eaIndex) {
        return nil;
    }
    NSString *blockIDList = eaIndex.attributes[@0].blockIDList;
    return blockIDList;
}

@end

@implementation PTYTextView(MouseHandler)

- (BOOL)mouseHandlerViewHasFocus:(PTYMouseHandler *)handler {
    return [[iTermController sharedInstance] frontTextView] == self;
}

- (void)mouseHandlerMakeKeyAndOrderFrontAndMakeFirstResponderAndActivateApp:(PTYMouseHandler *)sender {
    [[self window] makeKeyAndOrderFront:nil];
    [[self window] makeFirstResponder:self];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)mouseHandlerMakeFirstResponder:(PTYMouseHandler *)handler {
    [_delegate textViewDidReceiveSingleClick];
    [[self window] makeFirstResponder:self];
}

- (void)mouseHandler:(PTYMouseHandler *)handler willBeginDragPaneWithEvent:(NSEvent *)event {
    // In a float this moves the float, as dragging its title bar does.
    if (event.type == NSEventTypeLeftMouseDown && [_delegate textViewFloatingPaneMoveMouseDown:event]) {
        _movingFloatingPane = YES;
        return;
    }
    [_delegate textViewBeginDrag];
}

- (BOOL)mouseHandlerSessionIsLocked:(PTYMouseHandler *)handler {
    return [_delegate textViewIsLocked];
}

- (BOOL)mouseHandlerIsInKeyWindow:(PTYMouseHandler *)handler {
    return ([NSApp keyWindow] == [self window]);
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
                    clickPoint:(NSEvent *)event
                 allowOverflow:(BOOL)allowRightMarginOverflow
                    firstMouse:(BOOL)firstMouse {
    if (event.type == NSEventTypeLeftMouseUp && event.clickCount == 1) {
        DLog(@"mouseUp: textview handling single click");
        const NSPoint windowPoint = [event locationInWindow];
        const NSPoint enclosingViewPoint = [self.enclosingScrollView convertPoint:windowPoint fromView:nil];
        const NSPoint pointInSelf = [self.enclosingScrollView convertPoint:enclosingViewPoint toView:self];
        NSString *message = [_indicatorsHelper helpTextForIndicatorAt:enclosingViewPoint
                                                            sessionID:[_delegate.textViewVariablesScope valueForVariableName:iTermVariableKeySessionID]];
        if (message) {
            DLog(@"mouseUp: show indicator message");
            [self showIndicatorMessage:message at:enclosingViewPoint];
            return VT100GridCoordMake(-1, -1);
        }
        if (_drawingHelper.offscreenCommandLine) {
            DLog(@"mouseUp: reveal command line");
            NSRect rect = [iTermTextDrawingHelper offscreenCommandLineFrameForVisibleRect:[self adjustedDocumentVisibleRect]
                                                                                 cellSize:NSMakeSize(_charWidth, _lineHeight)
                                                                                 gridSize:VT100GridSizeMake(_dataSource.width, _dataSource.height)];
            const NSPoint viewPoint = [self convertPoint:windowPoint fromView:nil];
            if (NSPointInRect(viewPoint, rect)) {
                DLog(@"Highlight %@", @(_drawingHelper.offscreenCommandLine.absoluteLineNumber));
                [self highlightMarkOnLine:_drawingHelper.offscreenCommandLine.absoluteLineNumber - _dataSource.totalScrollbackOverflow
                             hasErrorCode:NO];
                [self scrollToAbsoluteOffset:_drawingHelper.offscreenCommandLine.absoluteLineNumber height:1];
                return VT100GridCoordMake(-1, -1);
            }
        }
        id<iTermFoldMarkReading> foldMark = [self foldMarkAtWindowCoord:event.locationInWindow];
        id<VT100ScreenMarkReading> commandMark = [self commandMarkAtWindowCoord:event.locationInWindow];
        id<iTermPathMarkReading> pathMark = [self pathMarkAtWindowCoord:event.locationInWindow];
        const VT100GridCoord coord = [self coordForPoint:pointInSelf allowRightMarginOverflow:NO];
        NSString *blockID = [self foldableBlockIDOnLine:coord.y];
        // A click anywhere on a folded line’s placeholder also unfolds. The fold
        // arrow in the margin (handled by foldMark above) remains the primary
        // affordance; this is the wider hit area.
        id<iTermFoldMarkReading> foldMarkOnLine = nil;
        if (coord.y >= 0 && !foldMark) {
            foldMarkOnLine = [[_dataSource foldMarksInRange:VT100GridRangeMake(coord.y, 1)] firstObject];
        }
        if (foldMark) {
            DLog(@"mouseUp: fold mark");
            [self unfoldMark:foldMark];
            return VT100GridCoordMake(-1, -1);
        } else if (pointInSelf.x < [iTermPreferences sideMargins] + PTYTextViewMarginClickGraceWidth &&
                   pointInSelf.x >= 0 &&
                   blockID != nil) {
            DLog(@"Clicked on unfolded block indicator");
            [self foldBlock:blockID];
        } else if (commandMark) {
            DLog(@"mouseUp: command mark");
            [self foldCommandMark:commandMark];
            return VT100GridCoordMake(-1, -1);
        } else if (pathMark) {
            __weak __typeof(self) weakSelf = self;
            [_selectCommandTimer release];
            _selectCommandTimer = nil;
            _selectCommandTimer = [[NSTimer scheduledTimerWithTimeInterval:[NSEvent doubleClickInterval]
                                                                   repeats:NO
                                                                     block:^(NSTimer * _Nonnull timer) {
                [weakSelf openPathMark:pathMark];
            }] retain];
        } else if (foldMarkOnLine) {
            DLog(@"mouseUp: click on folded line, unfolding");
            [self unfoldMark:foldMarkOnLine];
            return VT100GridCoordMake(-1, -1);
        } else if (!firstMouse) {
            if ([self revealAnnotationsAt:[self coordForEvent:event] toggle:YES]) {
                DLog(@"mouseUp: reveal annotation");
                return VT100GridCoordMake(-1, -1);
            }
            const NSPoint temp =
            [self clickPoint:event allowRightMarginOverflow:allowRightMarginOverflow];
            const VT100GridCoord selectAtCoord = VT100GridCoordMake(temp.x, temp.y);

            [_selectCommandTimer invalidate];
            [_selectCommandTimer release];
            _selectCommandTimer = nil;

            if ([iTermAdvancedSettingsModel useDoubleClickDelayForCommandSelection] &&
                [_delegate textViewMarkForCommandAt:selectAtCoord] != [_delegate textViewSelectedCommandMark]) {
                DLog(@"mouseUp: start timer for command selection");
                __weak __typeof(self) weakSelf = self;
                _selectCommandTimer = [[NSTimer scheduledTimerWithTimeInterval:[NSEvent doubleClickInterval]
                                                                       repeats:NO
                                                                         block:^(NSTimer * _Nonnull timer) {
                    [weakSelf selectCommandAt:selectAtCoord];
                }] retain];
            } else if (!handler.lastMouseDownRemovedSelection) {
                DLog(@"mouseUp: select a command");
                [self selectCommandAt:selectAtCoord];
            }
        }
    }
    const NSPoint temp =
    [self clickPoint:event allowRightMarginOverflow:allowRightMarginOverflow];
    return VT100GridCoordMake(temp.x, temp.y);
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
    clickPointWithRightMarginOverflowForEvent:(NSEvent *)event {
    const NSPoint point = [self clickPoint:event allowRightMarginOverflow:YES];
    return VT100GridCoordMake(point.x, point.y);
}

- (void)openPathMark:(id<iTermPathMarkReading>)pathMark {
    [_selectCommandTimer release];
    _selectCommandTimer = nil;
    [self.delegate textViewUserDidClickPathMark:pathMark];
}

- (void)mouseHandlerCancelSingleClick:(PTYMouseHandler *)sender {
    [_selectCommandTimer release];
    _selectCommandTimer = nil;
    [self.delegate textViewCancelSingleClick];
}

- (void)selectCommandAt:(VT100GridCoord)coord {
    [_delegate textViewSelectCommandRegionAtCoord:coord];
    [_selectCommandTimer release];
    _selectCommandTimer = nil;
}

// `visualCoord` is the cell under the mouse. Everything below looks cells up by logical coordinate.
- (void)mouseHandler:(PTYMouseHandler *)sender handleCommandShiftClickAtCoord:(VT100GridCoord)visualCoord {
    const VT100GridCoord coord = [self logicalCoordForVisualCoord:visualCoord];
    if ([iTermPreferences boolForKey:kPreferenceKeyCmdClickOpensURLs] &&
        [self isInUnderlinedRangeAtCoord:coord]) {
        const long long offset = self.dataSource.totalScrollbackOverflow;
        const VT100GridAbsCoord absCoord = VT100GridAbsCoordFromCoord(coord, offset);
        const VT100GridAbsWindowedRange absRange = [self selectionAbsRangeForSmartSelectionAt:absCoord];;
        if (VT100GridAbsCoordRangeLength(absRange.coordRange, self.dataSource.width) > 0) {
            iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
            BOOL valid;
            VT100GridWindowedRange relativeRange = VT100GridWindowedRangeFromAbsWindowedRangeSafe(absRange, offset, &valid);
            if (valid) {
                NSString *string = [extractor contentInRange:relativeRange
                                           attributeProvider:nil
                                                  nullPolicy:kiTermTextExtractorNullPolicyFromLastToEnd
                                                         pad:NO
                                          includeLastNewline:NO
                                      trimTrailingWhitespace:YES
                                                cappedAtSize:-1
                                                truncateTail:YES
                                           continuationChars:nil
                                                      coords:nil
                                           deduplicateDECDHL:NO];
                NSURL *url = [NSURL URLWithString:string];
                if (string.stringIsUrlLike &&
                    url != nil &&
                    [[NSWorkspace sharedWorkspace] it_urlIsLocallyOpenableWithUpsell:url]) {
                    const NSSize size = self.enclosingScrollView.frame.size;
                    [[NSWorkspace sharedWorkspace] it_openURL:url
                                                       target:nil
                                                configuration:[NSWorkspaceOpenConfiguration configuration]
                                                        style:size.width > size.height ? iTermOpenStyleVerticalSplit : iTermOpenStyleHorizontalSplit
                                                       upsell:YES
                                                       window:self.window];
                    return;
                }
            }
        }
    }

    // Handle OSC 8 URL shift-clicks.
    if (coord.x >= 0 && coord.y >= 0) {
        iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
        NSString *urlId = nil;
        NSString *target = nil;
        NSURL *url = [extractor urlOfHypertextLinkAt:coord urlId:&urlId target:&target];
        if (url && [[NSWorkspace sharedWorkspace] it_urlIsLocallyOpenableWithUpsell:url]) {
            const NSSize size = self.enclosingScrollView.frame.size;
            [[NSWorkspace sharedWorkspace] it_openURL:url
                                               target:target
                                        configuration:[NSWorkspaceOpenConfiguration configuration]
                                                style:size.width > size.height ? iTermOpenStyleVerticalSplit : iTermOpenStyleHorizontalSplit
                                               upsell:YES
                                               window:self.window];
            return;
        }
    }

    id<VT100ScreenMarkReading> mark = [_delegate textViewMarkForCommandAt:coord];
    if (!mark) {
        return;
    }
    const VT100GridCoordRange range = [self coordRangeForMark:mark];
    if (!VT100GridCoordRangeContainsCoord(range, coord)) {
        return;
    }

    const long long overflow = [_dataSource totalScrollbackOverflow];
    [_selection beginSelectionAtAbsCoord:VT100GridAbsCoordMake(0, range.start.y + overflow)
                                   mode:kiTermSelectionModeLine
                                 resume:NO
                                 append:NO];
    [_selection moveSelectionEndpointTo:VT100GridAbsCoordMake(self.dataSource.width, range.end.y + overflow - 1)];
    [_selection endLiveSelection];
}

- (BOOL)mouseHandlerInUnderlinedRangeForEvent:(NSEvent *)event {
    const VT100GridCoord coord = [self coordForEvent:event];
    if (VT100GridCoordEquals(coord, VT100GridCoordInvalid)) {
        return NO;
    }
    return [self isInUnderlinedRangeAtCoord:[self logicalCoordForVisualCoord:coord]];
}

// `coord` is logical, as is the underlined range.
- (BOOL)isInUnderlinedRangeAtCoord:(VT100GridCoord)coord {
    DLog(@"coord=%@", VT100GridCoordDescription(coord));
    if (VT100GridCoordEquals(coord, VT100GridCoordInvalid)) {
        return NO;
    }
    const VT100GridAbsCoord absCoord = VT100GridAbsCoordFromCoord(coord, self.dataSource.totalScrollbackOverflow);
    const VT100GridAbsWindowedRange underlinedRange = _drawingHelper.underlinedRange;
    DLog(@"underlinedRange=%@", VT100GridAbsWindowedRangeDescription(underlinedRange));
    return VT100GridAbsWindowedRangeContainsAbsCoord(underlinedRange, absCoord);
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler
      coordIsMutable:(VT100GridCoord)coord {
    return [self coordinateIsInMutableArea:coord];
}

- (MouseMode)mouseHandlerMouseMode:(PTYMouseHandler *)handler {
    return _dataSource.terminalMouseMode;
}

- (void)mouseHandlerDidSingleClick:(PTYMouseHandler *)handler event:(NSEvent *)event {
    // Annotations are stored by logical cell; the event gives the visual one under the mouse.
    const VT100GridCoord coord = [self logicalCoordForVisualCoord:[self coordForEvent:event]];
    const VT100GridCoordRange coordRange =
        VT100GridCoordRangeMake(coord.x,
                                coord.y,
                                coord.x + 1,
                                coord.y);
    if ([[self.dataSource annotationsInRange:coordRange] count]) {
        // If you clicked on an annotation we want to toggle it, not hide all of them.
        return;
    }

    [self hideAllAnnotations];
}

- (iTermSelection *)mouseHandlerCurrentSelection:(PTYMouseHandler *)handler {
    return _selection;
}

- (id<iTermImageInfoReading>)mouseHandler:(PTYMouseHandler *)handler imageAt:(VT100GridCoord)coord {
    return [self imageInfoAtCoord:coord];
}

- (BOOL)mouseHandlerReportingAllowed:(PTYMouseHandler *)handler {
    return [self.delegate xtermMouseReporting];
}

- (void)mouseHandlerLockScrolling:(PTYMouseHandler *)handler {
    // Lock auto scrolling while the user is selecting text, but not for a first-mouse event
    // because drags are ignored for those.
    [self lockScroll];
}

- (void)mouseHandlerDidMutateState:(PTYMouseHandler *)handler {
    // Make changes to selection appear right away.
    [self requestDelegateRedraw];
}

- (void)mouseHandlerDidInferScrollingIntent:(PTYMouseHandler *)handler trying:(BOOL)trying {
    [_delegate textViewThinksUserIsTryingToSendArrowKeysWithScrollWheel:trying];
}

- (void)mouseHandlerOpenTargetWithEvent:(NSEvent *)event
                           inBackground:(BOOL)inBackground
                                  style:(iTermOpenStyle)style
               smartSelectionActionsOnly:(BOOL)smartSelectionActionsOnly {
    [_urlActionHelper openTargetWithEvent:event
                             inBackground:inBackground
                                    style:style
                 smartSelectionActionsOnly:smartSelectionActionsOnly];
}

- (BOOL)mouseHandlerIsScrolledToBottom:(PTYMouseHandler *)handler {
    return [self scrolledToBottom];
}

- (void)mouseHandlerUnlockScrolling:(PTYMouseHandler *)handler {
    [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) setUserScroll:NO];
}

- (VT100GridCoord)mouseHandlerCoordForPointInWindow:(NSPoint)point {
    return [self coordForPointInWindow:point];
}

- (VT100GridCoord)mouseHandlerCoordForPointInView:(NSPoint)point {
    NSRect liveRect = [self liveRect];
    const int y = (point.y - liveRect.origin.y) / _lineHeight;
    // A point above or below the grid takes its column from the nearest row in it.
    const int height = [_dataSource height];
    const int line = [_dataSource numberOfLines] - height + MAX(0, MIN(height - 1, y));
    iTermColumnGeometry *geometry = [self columnGeometryForLine:line];
    VT100GridCoord coord = VT100GridCoordMake([iTermColumnGeometry columnForX:point.x - liveRect.origin.x
                                                                     geometry:geometry
                                                                    cellWidth:_charWidth
                                                         nextNeighborFraction:0],
                                              y);
    coord.x = MAX(0, coord.x);
    coord.y = MAX(0, coord.y);
    return coord;
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
    reportableCoordForVisualCoord:(VT100GridCoord)visualCoord {
    return [self mouseReportCoordForVisualCoord:visualCoord];
}

- (NSPoint)mouseHandlerReportablePointForPointInView:(NSPoint)point {
    NSRect liveRect = [self liveRect];
    const NSPoint limit = NSMakePoint(_charWidth * self.dataSource.width - 1,
                                      _lineHeight * self.dataSource.height - 1);
    return NSMakePoint(MAX(0, MIN(limit.x, point.x - liveRect.origin.x)),
                       MAX(0, MIN(limit.y, point.y - liveRect.origin.y)));

}

- (BOOL)mouseHandlerCanWriteToTTY:(PTYMouseHandler *)handler {
    return [self.delegate textViewCanWriteToTTY];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler viewCoordIsReportable:(NSPoint)point {
    const NSRect liveRect = [self liveRect];
    DLog(@"Point in view is %@, live rect is %@", NSStringFromPoint(point), NSStringFromRect(liveRect));
    return NSPointInRect(point, liveRect);
}

- (BOOL)mouseHandlerHasKittyDragOffer:(PTYMouseHandler *)handler {
    return [self.delegate textViewKittyDnDBridge].isOfferingDrags;
}

- (void)mouseHandlerKittyDragGestureDidEnd:(PTYMouseHandler *)handler {
    [[self.delegate textViewKittyDnDBridge] clearPendingDragGesture];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler
    reportKittyDragGestureWithEvent:(NSEvent *)event {
    iTermKittyDnDBridge *bridge = [self.delegate textViewKittyDnDBridge];
    DLog(@"reportKittyDragGestureWithEvent bridge=%@ isOfferingDrags=%d", bridge, bridge.isOfferingDrags);
    if (!bridge.isOfferingDrags) {
        return NO;
    }
    const NSPoint locationInView = [self convertPoint:event.locationInWindow fromView:nil];
    VT100GridCoord coord;
    NSPoint pixel;
    [self kittyDnDCoord:&coord pixel:&pixel forLocationInView:locationInView];
    [bridge noteDragGestureAtCellX:coord.x
                            cellY:coord.y
                           pixelX:(int)round(pixel.x)
                           pixelY:(int)round(pixel.y)
                            event:event];
    return YES;
}

- (void)mouseHandlerMoveCursorToCoord:(VT100GridCoord)coord
                             forEvent:(NSEvent *)event {
    BOOL verticalOk;
    if ([_delegate textViewShouldPlaceCursorAt:coord verticalOk:&verticalOk]) {
        [self placeCursorOnCurrentLineWithEvent:event verticalOk:verticalOk];
    }
}

- (void)mouseHandlerSetFindOnPageCursorCoord:(VT100GridCoord)clickPoint {
    VT100GridAbsCoord absCoord =
    VT100GridAbsCoordMake(clickPoint.x,
                          [_dataSource totalScrollbackOverflow] + clickPoint.y);
    [_findOnPageHelper setStartPoint:absCoord];
}

- (BOOL)mouseHandlerAtPasswordPrompt:(PTYMouseHandler *)handler {
    return _delegate.textViewPasswordInput;
}

- (VT100GridCoord)mouseHandlerCursorCoord:(PTYMouseHandler *)handler {
    return VT100GridCoordMake([_dataSource cursorX] - 1,
                              [_dataSource numberOfLines] - [_dataSource height] + [_dataSource cursorY] - 1);
}

- (void)mouseHandlerOpenPasswordManager:(PTYMouseHandler *)handler {
    [_delegate textViewDidSelectPasswordPrompt];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler
 getFindOnPageCursor:(VT100GridCoord *)coord {
    if (_findOnPageHelper.findCursor.type != FindCursorTypeCoord) {
        return NO;
    }
    const VT100GridAbsCoord findOnPageCursor = _findOnPageHelper.findCursor.coord;
    *coord = VT100GridCoordMake(findOnPageCursor.x,
                                findOnPageCursor.y -
                                [_dataSource totalScrollbackOverflow]);
    return YES;
}

- (void)mouseHandlerResetFindOnPageCursor:(PTYMouseHandler *)handler {
    [_findOnPageHelper resetFindCursor];
}

- (BOOL)mouseHandlerIsValid:(PTYMouseHandler *)handler {
    return _delegate != nil;
}

- (void)mouseHandlerCopy:(PTYMouseHandler *)handler {
    [self copySelectionAccordingToUserPreferences];
}

- (BOOL)mouseHandlerAnyReportingModeEnabled:(PTYMouseHandler *)handler {
    return [_delegate textViewAnyMouseReportingModeIsEnabled];
}

- (NSPoint)mouseHandler:(PTYMouseHandler *)handler
      viewCoordForEvent:(NSEvent *)event
                clipped:(BOOL)clipped {
    if (!clipped) {
        return [self pointForEvent:event];
    }
    return [self locationInTextViewFromEvent:event];
}

- (void)mouseHandler:(PTYMouseHandler *)handler sendFakeOtherMouseUp:(NSEvent *)event {
    [self otherMouseUp:event];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler
    reportMouseEvent:(NSEventType)eventType
           modifiers:(NSUInteger)modifiers
              button:(MouseButtonNumber)button
          coordinate:(VT100GridCoord)coord
               point:(NSPoint)point
              event:(NSEvent *)event
               delta:(CGSize)delta
allowDragBeforeMouseDown:(BOOL)allowDragBeforeMouseDown
            testOnly:(BOOL)testOnly {
    return [_delegate textViewReportMouseEvent:eventType
                                     modifiers:modifiers
                                        button:button
                                    coordinate:coord
                                         point:point
                                         delta:delta
                      allowDragBeforeMouseDown:allowDragBeforeMouseDown
                                      testOnly:testOnly];
}

- (BOOL)mouseHandlerViewIsFirstResponder:(PTYMouseHandler *)mouseHandler {
    return [_delegate textViewOrComposerIsFirstResponder];
}

- (BOOL)mouseHandlerShouldReportClicksAndDrags:(PTYMouseHandler *)mouseHandler {
    return [[self delegate] xtermMouseReportingAllowClicksAndDrags];
}

- (BOOL)mouseHandlerShouldReportScroll:(PTYMouseHandler *)mouseHandler {
    return [[self delegate] xtermMouseReportingAllowMouseWheel];
}

- (void)mouseHandlerJiggle:(PTYMouseHandler *)mouseHandler {
    [self scrollLineUp:nil];
    [self scrollLineDown:nil];
}

- (CGFloat)mouseHandler:(PTYMouseHandler *)mouseHandler accumulateScrollFromEvent:(NSEvent *)event {
    PTYScrollView *scrollView = (PTYScrollView *)self.enclosingScrollView;
    if (event.it_isVerticalScroll) {
        return [self scrollDeltaYAdjustedForMouseReporting:[scrollView accumulateVerticalScrollFromEvent:event]];
    }

    // Horizontal scroll
    CGFloat delta;
    if ([iTermAdvancedSettingsModel useModernScrollWheelAccumulator]) {
        delta = [_horizontalScrollAccumulator deltaForEvent:event increment:self.charWidth];
    } else {
        delta = [_horizontalScrollAccumulator legacyDeltaForEvent:event increment:self.charWidth];
    }
    return [self scrollDeltaXAdjustedForMouseReporting:delta];
}

- (void)mouseHandler:(PTYMouseHandler *)handler
          sendString:(NSString *)stringToSend
              latin1:(BOOL)forceLatin1 {
    if (forceLatin1) {
        [_delegate writeStringWithLatin1Encoding:stringToSend];
    } else {
        [_delegate writeTask:stringToSend];
    }
}

- (void)mouseHandlerRemoveSelection:(PTYMouseHandler *)mouseHandler {
    [self deselect];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)mouseHandler moveSelectionToPointInEvent:(NSEvent *)event {
    const NSPoint locationInTextView = [self locationInTextViewFromEvent:event];
    const NSPoint clickPoint = [self clickPoint:event allowRightMarginOverflow:YES];
    const int x = clickPoint.x;
    const int y = clickPoint.y;
    DLog(@"Update live selection during SCROLL");
    return [self moveSelectionEndpointToX:x Y:y locationInTextView:locationInTextView];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)mouseHandler moveSelectionToGridCoord:(VT100GridCoord)coord
           viewCoord:(NSPoint)locationInTextView {
    return [self moveSelectionEndpointToX:coord.x
                                        Y:coord.y
                       locationInTextView:locationInTextView];
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
    logicalCoordForVisualCoord:(VT100GridCoord)visualCoord {
    // The mouse handler's click may be the right edge of the row; see -logicalCellForVisualCoord:.
    return [self logicalCellForVisualCoord:visualCoord];
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
  logicalBoundaryForVisualBoundary:(VT100GridCoord)visualBoundary {
    return [self logicalBoundaryForVisualBoundary:visualBoundary];
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
logicalCoordForExtendingSelectionAtVisualCoord:(VT100GridCoord)visualCoord {
    return [self logicalCoordForExtendingSelectionAtVisualCoord:visualCoord];
}


- (NSString *)mouseHandler:(PTYMouseHandler *)mouseHandler
        stringForUpOrRight:(BOOL)upOrRight  // if NO, then down/left
                  vertical:(BOOL)vertical
                     flags:(NSEventModifierFlags)flags
                    latin1:(out BOOL *)forceLatin1 {
    const BOOL downOrLeft = !upOrRight;

    BOOL verticalOnly = NO;
    if ([self mouseHandlerAlternateScrollModeIsEnabled:mouseHandler verticalOnly:&verticalOnly]) {
        *forceLatin1 = YES;
        NSData *data;
        if (vertical) {
            data = downOrLeft ? [_dataSource.terminalOutput keyArrowDown:flags] :
            [_dataSource.terminalOutput keyArrowUp:flags];
        } else {
            if (verticalOnly) {
                return nil;
            }
            data = downOrLeft ? [_dataSource.terminalOutput keyArrowRight:flags] : [_dataSource.terminalOutput keyArrowLeft:flags];
        }
        return [[[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] autorelease];
    } else {
        *forceLatin1 = NO;
        if (!vertical) {
            // Legacy code path not supported
            return @"";
        }
        NSString *string = downOrLeft ? [iTermAdvancedSettingsModel alternateMouseScrollStringForDown] :
                                  [iTermAdvancedSettingsModel alternateMouseScrollStringForUp];
        return [string stringByExpandingVimSpecialCharacters];
    }
}

- (BOOL)mouseHandlerAlternateScrollModeIsEnabled:(PTYMouseHandler *)handler
                                    verticalOnly:(out BOOL *)verticalOnly {
    // The delegate always sets verticalOnly from the profile's restriction,
    // which holds whichever setting turned alternate mouse scroll on.
    const BOOL profileEnablesAlternateMouseScroll = [self.delegate textViewAlternateMouseScroll:verticalOnly];
    if ([iTermAdvancedSettingsModel alternateMouseScroll]) {
        DLog(@"Alternate mouse scroll on because of advanced setting having a non-default value");
        return YES;
    }
    if (profileEnablesAlternateMouseScroll) {
        return YES;
    }
    return self.dataSource.terminalAlternateScrollMode;
}

- (BOOL)mouseHandlerShowingAlternateScreen:(PTYMouseHandler *)mouseHandler {
    return self.dataSource.terminalSoftAlternateScreenMode;
}

- (void)mouseHandlerWillDrag:(PTYMouseHandler *)mouseHandler {
    [self removeUnderline];
}

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
           dragImage:(id<iTermImageInfoReading>)image
            forEvent:(NSEvent *)event {
    [self _dragImage:image forEvent:event];
}

- (NSString *)mouseHandlerSelectedText:(PTYMouseHandler *)mouseHandler {
    return [self selectedText];
}

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
            dragText:(NSString *)text
            forEvent:(NSEvent *)event {
    [self _dragText:text forEvent:event];
}

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
dragSemanticHistoryWithEvent:(NSEvent *)event
               coord:(VT100GridCoord)coord {
    [self handleSemanticHistoryItemDragWithEvent:event coord:coord];
}

- (id<iTermSwipeHandler>)mouseHandlerSwipeHandler:(PTYMouseHandler *)sender {
    return [self.delegate textViewSwipeHandler];
}

- (CGSize)scrollDeltaAdjustedForMouseReporting:(CGSize)delta {
    if (fabs(delta.width) > fabs(delta.height)) {
        return CGSizeMake([self scrollDeltaXAdjustedForMouseReporting:delta.width], 0);
    }
    return CGSizeMake(0, [self scrollDeltaYAdjustedForMouseReporting:delta.height]);
}

- (CGFloat)scrollDeltaYAdjustedForMouseReporting:(CGFloat)deltaY {
    return [self scrollDeltaWithUnit:self.enclosingScrollView.verticalLineScroll
                               delta:deltaY];
}

- (CGFloat)scrollDeltaXAdjustedForMouseReporting:(CGFloat)deltaX {
    return [self scrollDeltaWithUnit:self.charWidth delta:deltaX];
}

- (CGFloat)scrollDeltaWithUnit:(CGFloat)unit delta:(CGFloat)delta {
    if (![iTermAdvancedSettingsModel fastTrackpad]) {
        return delta;
    }
    // This value is used for mouse reporting and we need to report lines, not pixels.
    const CGFloat frac = delta / unit;
    if (frac < 0) {
        return floor(frac);
    }
    return ceil(frac);
}

- (CGSize)mouseHandlerAccumulatedDelta:(PTYMouseHandler *)sender
                              forEvent:(NSEvent *)event {
    CGSize delta = { 0 };
    if (event.type != NSEventTypeScrollWheel) {
        return delta;
    }
    if (event.it_isVerticalScroll) {
        delta.height = [_scrollAccumulator deltaForEvent:event
                                               increment:self.enclosingScrollView.verticalLineScroll];
    } else {
        delta.width = [_horizontalScrollAccumulator deltaForEvent:event
                                                        increment:self.charWidth];
    }
    return [self scrollDeltaAdjustedForMouseReporting:delta];
}

- (long long)mouseHandlerTotalScrollbackOverflow:(nonnull PTYMouseHandler *)sender {
    return _dataSource.totalScrollbackOverflow;
}

- (void)mouseHandlerSetClickCoord:(VT100GridCoord)coord
                           button:(NSInteger)button
                            count:(NSInteger)count
                        modifiers:(NSEventModifierFlags)modifiers
                      sideEffects:(iTermClickSideEffects)sideEffects
                            state:(iTermMouseState)state {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    [self.delegate textViewSetClickCoord:VT100GridAbsCoordFromCoord(coord, overflow)
                                  button:button
                                   count:count
                               modifiers:modifiers
                             sideEffects:sideEffects
                                   state:state];
}

- (void)mouseHandlerRedraw:(PTYMouseHandler *)mouseHandler {
    [self requestDelegateRedraw];
}

- (NSString *)mouseHandler:(PTYMouseHandler *)mouseHandler
             blockIDOnLine:(int)line {
    if (line < 0) {
        return nil;
    }
    BOOL changed = NO;
    NSString *blockID = [self updateHoverButtonsForLine:line changed:&changed];
    if (changed) {
        DLog(@"request delegate redraw");
        [self.delegate textViewUpdateTrackingAreas];
        [self requestDelegateRedraw];
    } else {
        DLog(@"no change");
    }
    return blockID;
}

// Return yes to short-circuit
- (BOOL)mouseHandlerMouseDownAt:(NSPoint)locationInWindow {
    NSPoint point = [self convertPoint:locationInWindow fromView:nil];
    DLog(@"TextView handling mouseDown at %@", NSStringFromPoint(point));
    if (!NSPointInRect(point, self.bounds)) {
        DLog(@"TextView handling mouseDown: not in bounds");
        return NO;
    }
    // First check direct button hits
    for (iTermTerminalButton *button in self.terminalButtons) {
        if (NSPointInRect(point, button.desiredFrame)) {
            if ([button mouseDownInside]) {
                [self requestDelegateRedraw];
            }
            return YES;
        }
        DLog(@"TextView handling mouseDown: not in %@ with frame %@", button.description, NSStringFromRect(button.desiredFrame));
    }
    // Check if click is within a pill container but between buttons
    iTermTerminalButton *buttonInPill = [self buttonInPillContainerAtPoint:point];
    if (buttonInPill) {
        if ([buttonInPill mouseDownInside]) {
            [self requestDelegateRedraw];
        }
        return YES;
    }
    DLog(@"TextView handling mouseDown: not in anything");
    return NO;
}

- (BOOL)mouseHandlerMouseUp:(NSEvent *)event {
    DLog(@"mouseUp: mouseHandlerMouseUp");
    if (event.clickCount != 1) {
        DLog(@"mouseUp: not a single click");
        [self.delegate textViewRemoveSelectedCommand];
        return NO;
    }
    const NSPoint locationInWindow = event.locationInWindow;
    NSPoint point = [self convertPoint:locationInWindow fromView:nil];
    if (!NSPointInRect(point, self.bounds)) {
        DLog(@"mouseUp: not in bounds");
        return NO;

    }
    BOOL clicked = NO;
    [self updateButtonHover:locationInWindow pressed:NO];
    for (iTermTerminalButton *button in self.terminalButtons) {
        if (!button.pressed) {
            DLog(@"mouseUp: %@ not pressed", button.description);
            continue;
        }
        clicked = clicked || button.pressed;
        if ([button mouseUpWithLocationInWindow:locationInWindow]) {
            [self requestDelegateRedraw];
        }
    }
    return clicked;
}

#pragma mark - iTermSecureInputRequesting

- (BOOL)isRequestingSecureInput {
    return [self.delegate textViewPasswordInput];
}

@end

@implementation PTYTextView(PointerDelegate)
- (void)pasteFromClipboardWithEvent:(NSEvent *)event {
    [self paste:nil];
}

- (void)pasteFromSelectionWithEvent:(NSEvent *)event {
    [self pasteSelection:nil];
}

- (void)openTargetWithEvent:(NSEvent *)event {
    [_urlActionHelper openTargetWithEvent:event inBackground:NO style:iTermOpenStyleTab smartSelectionActionsOnly:NO];
}

- (void)openTargetInBackgroundWithEvent:(NSEvent *)event {
    [_urlActionHelper openTargetWithEvent:event inBackground:YES style:iTermOpenStyleTab smartSelectionActionsOnly:NO];
}

- (void)smartSelectAndMaybeCopyWithEvent:(NSEvent *)event
                        ignoringNewlines:(BOOL)ignoringNewlines {
    [_selection endLiveSelection];
    [_urlActionHelper smartSelectAndMaybeCopyWithEvent:event
                                      ignoringNewlines:ignoringNewlines];
}

// Called for a right click that isn't control+click (e.g., two fingers on trackpad).
- (void)openContextMenuWithEvent:(NSEvent *)event {
    if ([self showCommandInfoForEvent:event]) {
        return;
    }

    NSPoint clickPoint = [self clickPoint:event allowRightMarginOverflow:NO];
    [_contextMenuHelper openContextMenuAt:VT100GridCoordMake(clickPoint.x, clickPoint.y)
                                    event:event];
}

- (void)extendSelectionWithEvent:(NSEvent *)event {
    if (![_selection hasSelection]) {
        return;
    }
    NSPoint clickPoint = [self clickPoint:event allowRightMarginOverflow:YES];
    const long long overflow = _dataSource.totalScrollbackOverflow;
    // The selection is logical; the click is visual.
    const VT100GridCoord coord =
        [self logicalCoordForExtendingSelectionAtVisualCoord:VT100GridCoordMake(clickPoint.x, clickPoint.y)];
    [_selection beginExtendingSelectionAt:VT100GridAbsCoordMake(coord.x, coord.y + overflow)];
    [_selection endLiveSelection];
    if ([iTermPreferences boolForKey:kPreferenceKeySelectionCopiesText]) {
        [self copySelectionAccordingToUserPreferences];
    }
}

- (void)quickLookWithEvent:(NSEvent *)event {
    [self handleQuickLookWithEvent:event];
}

- (void)copyLinkAddressWithEvent:(NSEvent *)event {
    NSPoint clickPoint = [self clickPoint:event allowRightMarginOverflow:NO];
    if (clickPoint.x < 0 || clickPoint.y < 0) {
        return;
    }
    // Links are found by logical cell; the click is on a visual cell.
    const VT100GridCoord coord = [self logicalCoordForVisualCoord:VT100GridCoordMake(clickPoint.x, clickPoint.y)];

    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    NSURL *url = [extractor urlOfHypertextLinkAt:coord urlId:nil target:nil];

    if (url) {
        NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
        [pasteboard declareTypes:@[ NSPasteboardTypeString ] owner:self];
        NSString *copyString = url.absoluteString;
        [pasteboard setString:copyString forType:NSPasteboardTypeString];
        [[PasteboardHistory sharedInstance] save:copyString];
        [ToastWindowController showToastWithMessage:NSLocalizedStringWithDefaultValue(@"PTYTextView.Copied", nil, [NSBundle mainBundle], @"Copied", @"Toast shown after copying text")
                                           duration:1
                                   screenCoordinate:[NSEvent mouseLocation]
                                          pointSize:12];
    }
}

- (void)copyOrPasteWithEvent:(NSEvent *)event {
    if ([self canCopy]) {
        [self copySelectionAccordingToUserPreferences];
        [self deselect];
    } else {
        [self paste:nil];
    }
}

- (void)nextTabWithEvent:(NSEvent *)event {
    [_delegate textViewSelectNextTab];
}

- (void)previousTabWithEvent:(NSEvent *)event {
    [_delegate textViewSelectPreviousTab];
}

- (void)nextWindowWithEvent:(NSEvent *)event {
    [_delegate textViewSelectNextWindow];
}

- (void)previousWindowWithEvent:(NSEvent *)event {
    [_delegate textViewSelectPreviousWindow];
}

- (void)movePaneWithEvent:(NSEvent *)event {
    [self movePane:nil];
}

- (void)sendEscapeSequence:(NSString *)text withEvent:(NSEvent *)event {
    [_delegate sendEscapeSequence:text];
}

- (void)sendHexCode:(NSString *)codes withEvent:(NSEvent *)event {
    [_delegate sendHexCode:codes];
}

- (void)sendText:(NSString *)text withEvent:(NSEvent *)event escaping:(iTermSendTextEscaping)escaping {
    [_delegate sendText:text escaping:escaping];
}

- (void)selectPaneLeftWithEvent:(NSEvent *)event {
    [_delegate selectPaneLeftInCurrentTerminal];
}

- (void)selectPaneRightWithEvent:(NSEvent *)event {
    [_delegate selectPaneRightInCurrentTerminal];
}

- (void)selectPaneAboveWithEvent:(NSEvent *)event {
    [_delegate selectPaneAboveInCurrentTerminal];
}

- (void)selectPaneBelowWithEvent:(NSEvent *)event {
    [_delegate selectPaneBelowInCurrentTerminal];
}

- (void)newWindowWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewCreateWindowWithProfileGuid:guid];
}

- (void)newTabWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewCreateTabWithProfileGuid:guid];
}

- (void)newVerticalSplitWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewSplitVertically:YES withProfileGuid:guid];
}

- (void)newHorizontalSplitWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewSplitVertically:NO withProfileGuid:guid];
}

- (void)newFloatingPaneWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewNewFloatingPaneWithProfileGuid:guid];
}

- (void)selectNextPaneWithEvent:(NSEvent *)event {
    [_delegate textViewSelectNextPane];
}

- (void)selectPreviousPaneWithEvent:(NSEvent *)event {
    [_delegate textViewSelectPreviousPane];
}

- (void)selectMenuItemWithIdentifier:(NSString *)identifier
                               title:(NSString *)title
                               event:(NSEvent *)event {
    [_delegate textViewSelectMenuItemWithIdentifier:identifier title:title];
}

- (void)advancedPasteWithConfiguration:(NSString *)configuration
                             fromSelection:(BOOL)fromSelection
                             withEvent:(NSEvent *)event {
    [self.delegate textViewPasteSpecialWithStringConfiguration:configuration
                                                 fromSelection:fromSelection];
}

- (void)invokeScriptFunction:(NSString *)function withEvent:(NSEvent *)event {
    [self.delegate textViewInvokeScriptFunction:function];
}

@end
