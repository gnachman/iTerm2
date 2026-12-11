//
//  iTermTextViewContextMenuHelper.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/30/20.
//

#import "iTermTextViewContextMenuHelper.h"

#import "DebugLogging.h"
#import "NSDictionary+iTerm.h"
#import "NSURL+iTerm.h"
#import "SmartSelectionController.h"
#import "VT100RemoteHost.h"
#import "VT100ScreenMark.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAPIHelper.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTermContextMenuUtilities.h"
#import "iTermExpressionEvaluator.h"
#import "iTermImageInfo.h"
#import "iTermPreferences.h"
#import "iTermScriptFunctionCall.h"
#import "iTermSelection.h"
#import "iTermTextExtractor.h"
#import "iTermURLActionFactory.h"
#import "iTermURLActionHelper.h"
#import "iTermVariableScope.h"
#import "iTermVariableScope+Session.h"
#import "iTermVariableScope+Tab.h"
#import "NSColor+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSStringITerm.h"
#import "RegexKitLite.h"
#import "URLAction.h"
#import "PTYWindow.h"
#import "WindowControllerInterface.h"

const int kMaxSelectedTextLengthForCustomActions = 400;

@interface iTermTextViewContextMenuHelper()<NSMenuItemValidation>
@end

@implementation iTermTextViewContextMenuHelper

- (instancetype)initWithURLActionHelper:(iTermURLActionHelper *)urlActionHelper {
    self = [super init];
    if (self) {
        _urlActionHelper = urlActionHelper;
    }
    return self;
}

- (NSDictionary<NSNumber *, NSString *> *)smartSelectionActionSelectorDictionary {
    // The selector's name must begin with contextMenuAction to
    // pass validateMenuItem.
    return @{ @(kOpenFileContextMenuAction): NSStringFromSelector(@selector(contextMenuActionOpenFile:)),
              @(kOpenUrlContextMenuAction): NSStringFromSelector(@selector(contextMenuActionOpenURL:)),
              @(kRunCommandContextMenuAction): NSStringFromSelector(@selector(contextMenuActionRunCommand:)),
              @(kRunCoprocessContextMenuAction): NSStringFromSelector(@selector(contextMenuActionRunCoprocess:)),
              @(kSendTextContextMenuAction): NSStringFromSelector(@selector(contextMenuActionSendText:)),
              @(kRunCommandInWindowContextMenuAction): NSStringFromSelector(@selector(contextMenuActionRunCommandInWindow:)),
              @(kCopyContextMenuAction): NSStringFromSelector(@selector(contextMenuActionCopy:))
    };
}

- (void)applyWindowAppearanceToMenu:(NSMenu *)menu {
    NSWindow *nsWindow = [self.delegate contextMenuViewForMenu:self].window;
    id<PTYWindow> window = nsWindow.ptyWindow;
    if (window.it_terminalWindowUseMinimalStyle) {
        NSColor *bgColor = window.it_terminalWindowDecorationBackgroundColor;
        NSAppearanceName name = bgColor.perceivedBrightness < 0.5 ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
        menu.appearance = [NSAppearance appearanceNamed:name];
    } else {
        menu.appearance = nsWindow.appearance;
    }
}

// This method is called by control-click or by clicking the hamburger icon in the session title bar.
// Two-finger tap (or presumably right click with a mouse) would go through mouseUp->
// PointerController->openContextMenuWithEvent.
- (NSMenu *)menuForEvent:(NSEvent *)theEvent {
    if (theEvent) {
        // Control-click
        if ([iTermPreferences boolForKey:kPreferenceKeyControlLeftClickBypassesContextMenu] &&
            [self.delegate contextMenuIsMouseEventReportable:self forEvent:theEvent]) {
            return nil;
        }
        NSPoint clickPoint = [self.delegate contextMenu:self clickPoint:theEvent allowRightMarginOverflow:NO];
        _validationClickPoint = VT100GridCoordMake(clickPoint.x, clickPoint.y);

        NSMenu *menu = [self contextMenuWithEvent:theEvent];
        menu.delegate = self;
        [self applyWindowAppearanceToMenu:menu];
        return menu;
    }
    // Hamburger icon in session title view.
    _validationClickPoint = VT100GridCoordMake(-1, -1);
    NSMenu *menu = [self titleBarMenu];
    _savedSelectedText = [self.delegate contextMenuSelectedText:self capped:0].copy;
    menu.delegate = self;
    [self applyWindowAppearanceToMenu:menu];
    return menu;
}

- (void)openContextMenuAt:(VT100GridCoord)clickPoint event:(NSEvent *)event {
    _validationClickPoint = clickPoint;
    NSMenu *menu = [self contextMenuWithEvent:event];
    menu.delegate = self;
    [self applyWindowAppearanceToMenu:menu];
    NSView *view = [self.delegate contextMenuViewForMenu:self];
    [NSMenu popUpContextMenu:menu withEvent:event forView:view];
    _validationClickPoint = VT100GridCoordMake(-1, -1);
}

- (id<VT100ScreenMarkReading>)markForClick:(NSEvent *)event requireMargin:(BOOL)requireMargin {
    NSPoint locationInWindow = [event locationInWindow];
    if (requireMargin && locationInWindow.x >= [iTermPreferences sideMargins]) {
        return nil;
    }
    iTermOffscreenCommandLine *offscreenCommandLine =
        [self.delegate contextMenu:self offscreenCommandLineForClickAt:event.locationInWindow];
    if (offscreenCommandLine) {
        return nil;
    }
    const NSPoint clickPoint = [self.delegate contextMenu:self
                                               clickPoint:event
                                 allowRightMarginOverflow:NO];
    const int y = clickPoint.y;
    if (requireMargin) {
        return [self.delegate contextMenu:self markOnLine:y];
    } else {
        return [self.delegate contextMenu:self markAtCoord:VT100GridCoordMake(clickPoint.x, clickPoint.y)];
    }
}

- (NSMenu *)timestampContextMenuWithEvent:(NSEvent *)event
                                 baseline:(NSTimeInterval)baseline
                              clickedTime:(NSTimeInterval)clickedTime {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Contextual Menu"];

    if (baseline != clickedTime) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.SetTimestampBaseline", nil, [NSBundle mainBundle], @"Set Baseline for Relative Timestamps", @"Context menu item to set the baseline time for relative timestamps")
                                                      action:@selector(setTimestampBaseline:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = @(clickedTime);
        [menu addItem:item];
    }
    if (baseline != 0) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.DisableRelativeTimestamps", nil, [NSBundle mainBundle], @"Disable Relative Timestamps", @"Context menu item to disable relative timestamps")
                                                      action:@selector(setTimestampBaseline:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = @0;
        [menu addItem:item];
    }
    return menu;
}

- (void)setTimestampBaseline:(NSMenuItem *)sender {
    [self.delegate contextMenuSetTimestampBaseline:[sender.representedObject doubleValue]];
}

- (NSMenu *)contextMenuWithEvent:(NSEvent *)event {
    NSTimeInterval baseline = 0;
    NSTimeInterval clickedTime = 0;
    if ([self.delegate contextMenuClickIsOnTimestamps:event
                                      currentBaseline:&baseline
                                          clickedTime:&clickedTime]) {
        return [self timestampContextMenuWithEvent:event
                                          baseline:baseline
                                       clickedTime:clickedTime];
    }
    const NSPoint clickPoint = [self.delegate contextMenu:self
                                               clickPoint:event
                                 allowRightMarginOverflow:NO];
    const int x = clickPoint.x;
    const int y = clickPoint.y;

    const VT100GridCoord coord = VT100GridCoordMake(x, y);
    const VT100GridCoord logicalCoord = [self.delegate contextMenu:self logicalCoordForVisualCoord:coord];
    id<iTermImageInfoReading> imageInfo = [self.delegate contextMenu:self imageInfoAtCoord:logicalCoord];

    const long long overflow = [self.delegate contextMenuTotalScrollbackOverflow:self];
    iTermSelection *selection = [self.delegate contextMenuSelection:self];
    const BOOL clickedInExistingSelection = [selection containsAbsCoord:VT100GridAbsCoordMake(logicalCoord.x, y + overflow)];
    if (!imageInfo &&
        !clickedInExistingSelection) {
        // Didn't click on selection.
        // Save the selection and do a smart selection. If we don't like the result, restore it.
        iTermSelection *savedSelection = [selection copy];
        [_urlActionHelper smartSelectWithEvent:event];
        NSCharacterSet *nonWhiteSpaceSet = [[NSCharacterSet whitespaceAndNewlineCharacterSet] invertedSet];
        NSString *text = [[self.delegate contextMenuSelectedText:self capped:0] copy];
        if (!text ||
            !text.length ||
            [text rangeOfCharacterFromSet:nonWhiteSpaceSet].location == NSNotFound) {
            // If all we selected was white space, undo it.
            [self.delegate contextMenu:self setSelection:savedSelection];
            _savedSelectedText = [[self.delegate contextMenuSelectedText:self capped:0] copy];
        } else {
            _savedSelectedText = text;
        }
    } else if (clickedInExistingSelection && [self.delegate contextMenuSelectionIsShort:self]) {
        _savedSelectedText = [[self.delegate contextMenuSelectedText:self capped:0] copy];
    }
    NSMenu *contextMenu = [self menuAtCoord:coord];

    id<VT100ScreenMarkReading> mark = [self.delegate contextMenu:self markOnLine:y];
    // The mark's first line is a command line the user ran, and -[mark description]
    // embeds it too, so redact both the mark and the command argument.
    RLog(@"contextMenuWithEvent:%@ x=%d, mark=%@, mark command=%@", event, x, RLogRedact(mark, mark.redactedDescription), RLogRedact([mark firstLineOfCommand], @([mark firstLineOfCommand].length)));
    [self addFoldUnfoldMenuItemForLine:y contextMenu:contextMenu];
    if (mark.name) {
        NSMenuItem *nameItem = [[NSMenuItem alloc] initWithTitle:mark.name action:nil keyEquivalent:@""];

        NSMenuItem *removeItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.RemoveNamedMark", nil, [NSBundle mainBundle], @"Remove Named Mark", @"Context menu item to remove a named mark") action:@selector(removeNamedMark:) keyEquivalent:@""];
        removeItem.target = self;
        removeItem.representedObject = mark;

        [contextMenu insertItem:nameItem atIndex:0];
        [contextMenu insertItem:removeItem atIndex:1];
        [contextMenu insertItem:[NSMenuItem separatorItem] atIndex:2];
    }
    if (mark && mark.hasNonEmptyCommand) {
        NSMenuItem *markItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.CommandInfo", nil, [NSBundle mainBundle], @"Command Info", @"Context menu item to reveal command info")
                                                          action:@selector(revealCommandInfo:)
                                                   keyEquivalent:@""];
        markItem.target = self;
        markItem.representedObject = mark;
        [contextMenu insertItem:markItem atIndex:0];
        NSInteger nextIndex = 1;
#if DEBUG
        NSMenuItem *aidItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"aid: %@ (parent: %@)",
                                                                 mark.aid ?: @"(none)",
                                                                 mark.parentAid ?: @"(none)"]
                                                         action:nil
                                                  keyEquivalent:@""];
        aidItem.enabled = NO;
        [contextMenu insertItem:aidItem atIndex:nextIndex++];
#endif
        [contextMenu insertItem:[NSMenuItem separatorItem] atIndex:nextIndex];
    }
    return contextMenu;
}

- (void)addFoldUnfoldMenuItemForLine:(int)y contextMenu:(NSMenu *)contextMenu {
    id<iTermFoldMarkReading> foldMark = [self.delegate contextMenuFoldAtLine:y];
    id<VT100ScreenMarkReading> mark = [self.delegate contextMenuCommandWithOutputAtLine:y];

    if (foldMark) {
        NSMenuItem *markItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.Unfold", nil, [NSBundle mainBundle], @"Unfold", @"Context menu item to unfold folded lines")
                                                          action:@selector(unfoldMark:)
                                                   keyEquivalent:@""];
        markItem.target = self;
        markItem.representedObject = foldMark;
        [contextMenu insertItem:markItem atIndex:0];
        [contextMenu insertItem:[NSMenuItem separatorItem] atIndex:1];
    } else if (mark && mark.hasNonEmptyCommand && [self.delegate contextMenu:self markShouldBeFoldable:mark]) {
        NSMenuItem *markItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.Fold", nil, [NSBundle mainBundle], @"Fold", @"Context menu item to fold command output")
                                                          action:@selector(foldCommandMark:)
                                                   keyEquivalent:@""];
        markItem.target = self;
        markItem.representedObject = mark;
        [contextMenu insertItem:markItem atIndex:0];
        [contextMenu insertItem:[NSMenuItem separatorItem] atIndex:1];
    }
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if ([item action] == @selector(downloadWithSCP:)) {
        if (![self.delegate contextMenuSelectionIsReasonable:self])  {
            return NO;
        }
        __block BOOL result = NO;
        iTermSelection *selection = [self.delegate contextMenuSelection:self];
        const BOOL valid =
        [self.delegate contextMenu:self withRelativeCoord:selection.lastAbsRange.coordRange.start block:^(VT100GridCoord coord) {
            const BOOL haveShortSelection = [self.delegate contextMenuSelectionIsShort:self];
            NSString *selectedText = [self.delegate contextMenuSelectedText:self capped:0];
            result = (haveShortSelection &&
                      [selection hasSelection] &&
                      [self.delegate contextMenu:self scpPathForFile:selectedText onLine:coord.y] != nil);
        }];
        return (valid && result);
    }
    if ([item action] == @selector(restartSession:)) {
        return [self.delegate contextMenuSessionCanBeRestarted:self];
    }
    // Disable move/swap when the pane is locked or the window's layout is locked.
    if ([item action] == @selector(movePane:) ||
        [item action] == @selector(swapSessions:)) {
        return ![self.delegate contextMenuIsLocked:self] && ![self.delegate contextMenuWindowIsLayoutLocked:self];
    }
    // A float cannot be split. Other ways to split one go to a tiled pane instead, but these
    // items name this pane.
    if (([item action] == @selector(splitTextViewVertically:) ||
         [item action] == @selector(splitTextViewHorizontally:)) &&
        [self.delegate contextMenuSessionIsFloating:self]) {
        return NO;
    }
    // These change the window's layout (split a pane or close a pane), so disable
    // them when the window's layout is locked.
    if ([item action] == @selector(splitTextViewVertically:) ||
        [item action] == @selector(splitTextViewHorizontally:) ||
        [item action] == @selector(closeTextViewSession:)) {
        return ![self.delegate contextMenuWindowIsLayoutLocked:self];
    }
    if ([item action] == @selector(dockFloatingPaneFromContextMenu:)) {
        return [self.delegate contextMenuCanDockFloatingPane:self];
    }
    if ([item action] == @selector(moveSessionToFloatingPaneFromContextMenu:)) {
        return [self.delegate contextMenuCanFloatPane:self];
    }
    if ([item action] == @selector(bringFloatingPaneToFrontFromContextMenu:) ||
        [item action] == @selector(sendFloatingPaneToBackFromContextMenu:)) {
        return YES;
    }
    if ([item action] == @selector(toggleBroadcastingInput:) ||
        [item action] == @selector(toggleLock:) ||
        [item action] == @selector(lockAllInTab:) ||
        [item action] == @selector(unlockAllInTab:) ||
        [item action] == @selector(editTextViewSession:) ||
        [item action] == @selector(clearTextViewBuffer:) ||
        [item action] == @selector(reRunCommand:) ||
        [item action] == @selector(saveImageAs:) ||
        [item action] == @selector(copyImage:) ||
        [item action] == @selector(openImage:) ||
        [item action] == @selector(togglePauseAnimatingImage:) ||
        [item action] == @selector(inspectImage:) ||
        [item action] == @selector(apiMenuItem:) ||
        [item action] == @selector(copyLinkAddress:) ||
        [item action] == @selector(copyDetectedURL:) ||
        [item action] == @selector(copyString:) ||
        [item action] == @selector(copyData:) ||
        [item action] == @selector(replaceWithPrettyJSON:) ||
        [item action] == @selector(replaceWithBase64Decoded:) ||
        [item action] == @selector(replaceWithBase64Encoded:) ||
        [item action] == @selector(revealCommandInfo:) ||
        [item action] == @selector(removeNamedMark:)) {
        return YES;
    }
    if ([item action] == @selector(stopCoprocess:)) {
        return [self.delegate contextMenuHasCoprocess:self];
    }
    if ([item action] == @selector(bury:)) {
        return [self.delegate contextMenuCanBurySession:self];
    }
    if ([item action] == @selector(selectCommandOutput:)) {
        id<VT100ScreenMarkReading> commandMark = [item representedObject];
        return [self.delegate contextMenu:self hasOutputForCommandMark:commandMark];
    }
    if ([item action] == @selector(openURLInVerticalSplitPane:) ||
        [item action] == @selector(openURLInHorizontalSplitPane:) ||
        [item action] == @selector(openURLInFloatingPane:)) {
        // These explicitly split the current window, so disable them when its
        // layout is locked (parallel to the greyed-out Split Pane menu items).
        iTermSelection *selection = [self.delegate contextMenuSelection:self];
        return selection.hasSelection && ![self.delegate contextMenuWindowIsLayoutLocked:self];
    }
    if ([item action] == @selector(sendSelection:) ||
        [item action] == @selector(addNote:) ||
        [item action] == @selector(mail:) ||
        [item action] == @selector(browse:) ||
        [item action] == @selector(quickLook:) ||
        [item action] == @selector(searchInBrowser:) ||
        [item action] == @selector(addTrigger:) ||
        [item action] == @selector(saveSelectionAsSnippet:)) {
        iTermSelection *selection = [self.delegate contextMenuSelection:self];
        return selection.hasSelection;
    }

    if ([item action] == @selector(showNotes:)) {
        if (self.validationClickPoint.x < 0) {
            return NO;
        }
        const VT100GridCoord logicalClickPoint = [self.delegate contextMenu:self
                                                 logicalCoordForVisualCoord:_validationClickPoint];
        const VT100GridCoordRange range = VT100GridCoordRangeMake(logicalClickPoint.x,
                                                                  logicalClickPoint.y,
                                                                  logicalClickPoint.x + 1,
                                                                  logicalClickPoint.y);
        return [self.delegate contextMenu:self hasOpenAnnotationInRange:range];
    }
    if (item.action == @selector(foldCommandMark:) || item.action == @selector(unfoldMark:)) {
        return YES;
    }
    if (item.action == @selector(setTimestampBaseline:)) {
        return YES;
    }
    if ([self.smartSelectionActionSelectorDictionary.allValues containsObject:NSStringFromSelector(item.action)]) {
        return YES;
    }

    return NO;
}

#pragma mark - Private


// `coord` is the visual cell clicked, or (-1, -1) when there was no click.
- (NSMenu *)menuAtCoord:(VT100GridCoord)coord {
    NSMenu *theMenu;
    const VT100GridCoord logicalCoord = [self.delegate contextMenu:self logicalCoordForVisualCoord:coord];

    // Allocate a menu
    theMenu = [[NSMenu alloc] initWithTitle:@"Contextual Menu"];
    id<iTermImageInfoReading> imageInfo = [self.delegate contextMenu:self imageInfoAtCoord:logicalCoord];
    if (imageInfo) {
        // Show context menu for an image.
        NSArray *entryDicts;
        if (imageInfo.broken) {
            entryDicts =
                @[ @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.SaveFileAs", nil, [NSBundle mainBundle], @"Save File As…", @"Context menu item to save a file"),
                      @"selector": NSStringFromSelector(@selector(saveImageAs:)) },
                   @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.CopyFile", nil, [NSBundle mainBundle], @"Copy File", @"Context menu item to copy a file"),
                      @"selector": NSStringFromSelector(@selector(copyImage:)) },
                   @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.OpenFile", nil, [NSBundle mainBundle], @"Open File", @"Context menu item to open a file"),
                      @"selector": NSStringFromSelector(@selector(openImage:)) },
                   @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.Inspect", nil, [NSBundle mainBundle], @"Inspect", @"Context menu item to inspect an image"),
                      @"selector": NSStringFromSelector(@selector(inspectImage:)) } ];
        } else {
            entryDicts =
                @[ @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.SaveImageAs", nil, [NSBundle mainBundle], @"Save Image As…", @"Context menu item to save an image"),
                      @"selector": NSStringFromSelector(@selector(saveImageAs:)) },
                   @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.CopyImage", nil, [NSBundle mainBundle], @"Copy Image", @"Context menu item to copy an image"),
                      @"selector": NSStringFromSelector(@selector(copyImage:)) },
                   @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.OpenImage", nil, [NSBundle mainBundle], @"Open Image", @"Context menu item to open an image"),
                      @"selector": NSStringFromSelector(@selector(openImage:)) },
                   @{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.Inspect", nil, [NSBundle mainBundle], @"Inspect", @"Context menu item to inspect an image"),
                      @"selector": NSStringFromSelector(@selector(inspectImage:)) } ];
        }
        if (imageInfo.animated || imageInfo.paused) {
            NSString *selector = NSStringFromSelector(@selector(togglePauseAnimatingImage:));
            if (imageInfo.paused) {
                entryDicts = [entryDicts arrayByAddingObject:@{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.ResumeAnimating", nil, [NSBundle mainBundle], @"Resume Animating", @"Context menu item to resume animating an image"),
                                                                @"selector": selector }];
            } else {
                entryDicts = [entryDicts arrayByAddingObject:@{ @"title": NSLocalizedStringWithDefaultValue(@"ContextMenu.StopAnimating", nil, [NSBundle mainBundle], @"Stop Animating", @"Context menu item to stop animating an image"),
                                                                @"selector": selector }];
            }
        }
        for (NSDictionary *entryDict in entryDicts) {
            NSMenuItem *item;

            item = [[NSMenuItem alloc] initWithTitle:entryDict[@"title"]
                                              action:NSSelectorFromString(entryDict[@"selector"])
                                       keyEquivalent:@""];
            [item setRepresentedObject:imageInfo];
            item.target = self;
            [theMenu addItem:item];
        }
        return theMenu;
    }

    const BOOL haveShortSelection = [self.delegate contextMenuSelectionIsShort:self];
    NSString *shortSelectedText = nil;
    {
        BOOL needSeparator = NO;
        if (haveShortSelection) {
            shortSelectedText = [self.delegate contextMenuSelectedText:self capped:0];
            NSArray<iTermTuple<NSString *, NSString *> *> *synonyms = [shortSelectedText helpfulSynonyms];
            needSeparator = synonyms.count > 0;
            for (iTermTuple<NSString *, NSString *> *tuple in synonyms) {
                NSMenuItem *theItem = [[NSMenuItem alloc] init];
                theItem.title = tuple.firstObject;
                theItem.representedObject = tuple.secondObject;
                theItem.target = self;
                theItem.action = @selector(copyString:);
                [theMenu addItem:theItem];
            }
            if ([iTermContextMenuUtilities addMenuItemForColors:shortSelectedText menu:theMenu index:theMenu.itemArray.count]) {
                needSeparator = YES;
            }
            const NSInteger initialCount = theMenu.itemArray.count;
            if ([iTermContextMenuUtilities addMenuItemForBase64Encoded:shortSelectedText menu:theMenu index:theMenu.itemArray.count selector:@selector(copyData:) target:nil] > initialCount) {
                needSeparator = YES;
            }
        }
        if ([self.delegate contextMenuSelectionIsReasonable:self]) {
            NSString *text = [self.delegate contextMenuSelectedText:self capped:0];
            NSInteger initialCount = theMenu.itemArray.count;
            [iTermContextMenuUtilities addMenuItemsForNumericConversions:text menu:theMenu index:theMenu.itemArray.count selector:@selector(copyString:) target:nil];

            NSString *unstrippedSelectedText = [self.delegate contextMenuUnstrippedSelectedText:self capped:0];
            if ([iTermContextMenuUtilities addMenuItemsToCopyBase64:unstrippedSelectedText
                                                               menu:theMenu
                                                              index:theMenu.itemArray.count
                                                  selectorForString:@selector(copyString:)
                                                    selectorForData:@selector(copyData:)
                                                             target:self] > initialCount) {
                needSeparator = YES;
            }

            NSArray<iTermSelectionReplacement *> *replacements = [self.delegate contextMenuSelectionReplacements:self];
            if (replacements.count > 0){
                [theMenu addItem:[NSMenuItem separatorItem]];
            }
            for (iTermSelectionReplacement *replacement in replacements) {
                NSMenuItem *item = [[NSMenuItem alloc] init];
                item.target = self;
                item.representedObject = replacement;
                [theMenu addItem:item];
                needSeparator = YES;

                switch (replacement.kind) {
                    case iTermSelectionReplacementKindJson:
                        item.title = NSLocalizedStringWithDefaultValue(@"ContextMenu.ReplacePrettyJSON", nil, [NSBundle mainBundle], @"Replace with Pretty-Printed JSON", @"Context menu item to replace selection with pretty-printed JSON");
                        item.action = @selector(replaceWithPrettyJSON:);
                        break;

                    case iTermSelectionReplacementKindBase64Decode:
                        item.title = NSLocalizedStringWithDefaultValue(@"ContextMenu.ReplaceBase64Decoded", nil, [NSBundle mainBundle], @"Replace with Base64-Decoded Value", @"Context menu item to replace selection with base64-decoded value");
                        item.action = @selector(replaceWithBase64Decoded:);
                        break;

                    case iTermSelectionReplacementKindBase64Encode:
                        item.title = NSLocalizedStringWithDefaultValue(@"ContextMenu.ReplaceBase64Encoded", nil, [NSBundle mainBundle], @"Replace with Base64-Encoded Value", @"Context menu item to replace selection with base64-encoded value");
                        item.action = @selector(replaceWithBase64Encoded:);
                        break;
                }
            }
        }
        if (needSeparator) {
            [theMenu addItem:[NSMenuItem separatorItem]];
        }
    }
    iTermSelection *selection = [self.delegate contextMenuSelection:self];
    if (selection.length == 1) {
        iTermSubSelection *sub = selection.allSubSelections.firstObject;
        [self.delegate contextMenu:self withRelativeCoord:sub.absRange.coordRange.start block:^(VT100GridCoord coord) {
            iTermTextExtractor *extractor = [self.delegate contextMenuTextExtractor:self];
            const screen_char_t c = [extractor characterAt:coord];
            NSString *description = ScreenCharDescription(c);
            if (description) {
                iTermExternalAttribute *ea = [extractor externalAttributesAt:coord];
                if (ea) {
                    description = [NSString stringWithFormat:@"%@; %@", description, [ea humanReadableDescription]];
                }
                NSMenuItem *theItem = [[NSMenuItem alloc] init];
                theItem.title = description;
                [theMenu addItem:theItem];
            }
        }];
    }

    // Menu items for acting on text selections
    const BOOL sshIntegrationDownload = [self.delegate contextMenuWillDownloadWithSSHIntegrationOnAbsLine:selection.lastAbsRange.coordRange.start.y];

    __block NSString *scpTitle = sshIntegrationDownload ? NSLocalizedStringWithDefaultValue(@"ContextMenu.DownloadUsingSSHIntegration", nil, [NSBundle mainBundle], @"Download using SSH Integration", @"Context menu item to download a file using SSH integration") : NSLocalizedStringWithDefaultValue(@"ContextMenu.DownloadWithScp", nil, [NSBundle mainBundle], @"Download with scp", @"Context menu item to download a file with scp");
    if (haveShortSelection) {
        [self.delegate contextMenu:self withRelativeCoord:selection.lastAbsRange.coordRange.start block:^(VT100GridCoord coord) {
            SCPPath *scpPath = [self.delegate contextMenu:self scpPathForFile:shortSelectedText onLine:coord.y];
            if (scpPath) {
                // Complete per-case sentences (not a translated method phrase spliced into a frame):
                // the only interpolated value is the hostname.
                scpTitle = sshIntegrationDownload
                    ? [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ContextMenu.DownloadUsingSSHFromHost", nil, [NSBundle mainBundle], @"Download using SSH Integration from %@", @"Context menu item to download a file using SSH integration; %@ is the hostname"), scpPath.hostname]
                    : [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ContextMenu.DownloadWithScpFromHost", nil, [NSBundle mainBundle], @"Download with scp from %@", @"Context menu item to download a file with scp; %@ is the hostname"), scpPath.hostname];
            }
        }];
    }

    void (^add)(NSString *, SEL) = ^(NSString *title, SEL selector) {
        [theMenu addItemWithTitle:title
                         action:selector
                    keyEquivalent:@""];
        [[theMenu itemAtIndex:[theMenu numberOfItems] - 1] setTarget:self];
    };
    add(scpTitle, @selector(downloadWithSCP:));
    // Same URL construction as browse: uses, so the items only appear when choosing one
    // would open something. Issue 13092.
    NSURL *selectionURL = shortSelectedText ? [iTermURLActionFactory urlForUserSuppliedString:shortSelectedText guessingScheme:YES] : nil;
    if (selectionURL) {
        add(NSLocalizedStringWithDefaultValue(@"ContextMenu.OpenSelectionAsURL", nil, [NSBundle mainBundle], @"Open Selection as URL", @"Context menu item to open the selected text as a URL"), @selector(browse:));
        if ([[NSWorkspace sharedWorkspace] it_urlIsConditionallyLocallyOpenable:selectionURL]) {
            add(NSLocalizedStringWithDefaultValue(@"ContextMenu.OpenURLInVerticalSplitPane", nil, [NSBundle mainBundle], @"Open URL in Vertical Split Pane", @"Context menu item to open a URL in a vertical split pane"), @selector(openURLInVerticalSplitPane:));
            add(NSLocalizedStringWithDefaultValue(@"ContextMenu.OpenURLInHorizontalSplitPane", nil, [NSBundle mainBundle], @"Open URL in Horizontal Split Pane", @"Context menu item to open a URL in a horizontal split pane"), @selector(openURLInHorizontalSplitPane:));
            add(NSLocalizedStringWithDefaultValue(@"ContextMenu.OpenURLInFloatingPane", nil, [NSBundle mainBundle], @"Open URL in Floating Pane", @"Context menu item to open a URL in a new floating pane, which floats over the tab’s split panes"), @selector(openURLInFloatingPane:));
            [theMenu addItem:[NSMenuItem separatorItem]];
        }
    }
    if (shortSelectedText && [self.delegate contextMenu:self canQuickLookURL:[NSURL URLWithUserSuppliedString:shortSelectedText]]) {
        add(NSLocalizedStringWithDefaultValue(@"ContextMenu.QuickLookLink", nil, [NSBundle mainBundle], @"Quick Look Link", @"Context menu item to Quick Look a link"), @selector(quickLook:));
    }
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SearchWebForSelection", nil, [NSBundle mainBundle], @"Search the Web for Selection", @"Context menu item to search the web for the selected text"), @selector(searchInBrowser:));

    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SendEmailToSelectedAddress", nil, [NSBundle mainBundle], @"Send Email to Selected Address", @"Context menu item to send email to the selected address"), @selector(mail:));
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.AddTrigger", nil, [NSBundle mainBundle], @"Add Trigger…", @"Context menu item to add a trigger"), @selector(addTrigger:));

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];

    // Custom actions
    if ([selection hasSelection] &&
        [selection length] < kMaxSelectedTextLengthForCustomActions &&
        coord.y >= 0) {
        NSString *selectedText = [self.delegate contextMenuSelectedText:self capped:1024];
        if ([self addCustomActionsToMenu:theMenu matchingText:selectedText line:coord.y]) {
            [theMenu addItem:[NSMenuItem separatorItem]];
        }
    }

    if ([self addAPIProvidedMenuItems:theMenu]) {
        [theMenu addItem:[NSMenuItem separatorItem]];
    }

    // Split pane options
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SplitPaneVertically", nil, [NSBundle mainBundle], @"Split Pane Vertically", @"Context menu item to split the pane vertically"), @selector(splitTextViewVertically:));
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SplitPaneHorizontally", nil, [NSBundle mainBundle], @"Split Pane Horizontally", @"Context menu item to split the pane horizontally"), @selector(splitTextViewHorizontally:));
    if ([iTermPreferences boolForKey:kPreferenceKeyMenuActionImages]) {
        NSInteger n = theMenu.numberOfItems;
        theMenu.itemArray[n - 2].image = [NSImage imageWithSystemSymbolName:@"square.split.2x1.fill"
                                                   accessibilityDescription:nil];
        theMenu.itemArray[n - 1].image = [NSImage imageWithSystemSymbolName:@"square.split.1x2.fill"
                                                   accessibilityDescription:nil];
    }

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];

    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.MoveSessionToSplitPane", nil, [NSBundle mainBundle], @"Move Session to Split Pane", @"Context menu item to move the session to a split pane"), @selector(movePane:));
    // Like Move Session to Tab, this appears only where it applies: not for a float, not for the
    // only tiled pane, and not where the tab cannot take a float.
    if ([self.delegate contextMenuCanFloatPane:self]) {
        add(NSLocalizedStringWithDefaultValue(@"ContextMenu.MoveSessionToFloatingPane", nil, [NSBundle mainBundle], @"Move Session to Floating Pane", @"Context menu item that lifts the session out of the tab’s split pane layout and makes it a floating pane, which floats over the split panes"), @selector(moveSessionToFloatingPaneFromContextMenu:));
    }
    if ([self.delegate contextMenuCurrentTabHasMultipleSessions:self]) {
        NSMenuItem *item = [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.MoveSessionToTab", nil, [NSBundle mainBundle], @"Move Session to Tab", @"Context menu item to move the session to a tab")
                                              action:@selector(moveSessionToTab:)
                                       keyEquivalent:@""];
        item.representedObject = [self.delegate contextMenuSessionScope:self].ID;
    }
    [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.MoveSessionToWindow", nil, [NSBundle mainBundle], @"Move Session to Window", @"Context menu item to move the session to a window")
                     action:@selector(moveSessionToWindow:)
                keyEquivalent:@""];
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SwapWithSession", nil, [NSBundle mainBundle], @"Swap With Session…", @"Context menu item to swap with another session"), @selector(swapSessions:));

    if ([self.delegate contextMenuSessionIsFloating:self]) {
        // This is also the floating pane's title bar menu.
        [theMenu addItem:[NSMenuItem separatorItem]];
        add(NSLocalizedStringWithDefaultValue(@"ContextMenu.DockFloatingPane", nil, [NSBundle mainBundle], @"Dock Floating Pane", @"Context menu item that moves a floating pane into the tab's split pane layout"), @selector(dockFloatingPaneFromContextMenu:));
        add(NSLocalizedStringWithDefaultValue(@"ContextMenu.BringFloatingPaneToFront", nil, [NSBundle mainBundle], @"Bring to Front", @"Context menu item that puts a floating pane in front of the tab's other floating panes"), @selector(bringFloatingPaneToFrontFromContextMenu:));
        add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SendFloatingPaneToBack", nil, [NSBundle mainBundle], @"Send to Back", @"Context menu item that puts a floating pane behind the tab's other floating panes"), @selector(sendFloatingPaneToBackFromContextMenu:));
    }

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];

    // Copy,  paste, and save
    [theMenu addItemWithTitle:iTermLocalizedCopy()
                     action:@selector(copy:) keyEquivalent:@""];

    // Don't attempt to extract a URL from invalid coordinates (-1,-1) if opened from the session titlebar
    if (coord.x >= 0 && coord.y >= 0) {
        iTermTextExtractor *extractor = [self.delegate contextMenuTextExtractor:self];
        NSString *urlID;
        NSURL *url = [extractor urlOfHypertextLinkAt:logicalCoord urlId:&urlID target:nil];
        if (url) {
            NSMenuItem *item = [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.CopyLinkAddress", nil, [NSBundle mainBundle], @"Copy Link Address", @"Context menu item to copy a hyperlink address") action:@selector(copyLinkAddress:) keyEquivalent:@""];
            item.target = self;
            item.representedObject = url;
        } else {
            // Offer to copy the URL that ⌘-click would open, stitching hard newlines
            // out of wrapped URLs so a clean link can be pasted elsewhere. Only shown
            // when there's genuinely a URL under the cursor.
            NSURL *detectedURL = [_urlActionHelper urlForCopyAtCoord:coord];
            if (detectedURL) {
                NSMenuItem *item = [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.CopyURL", nil, [NSBundle mainBundle], @"Copy URL", @"Context menu item to copy a detected URL") action:@selector(copyDetectedURL:) keyEquivalent:@""];
                item.target = self;
                item.representedObject = detectedURL;
            }
        }
    }
    
    [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"General.Paste", nil, [NSBundle mainBundle], @"Paste", @"Paste menu item")
                     action:@selector(paste:) keyEquivalent:@""];
    [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"General.Save", nil, [NSBundle mainBundle], @"Save", @"Save: used on buttons and menu items")
                     action:@selector(saveDocumentAs:) keyEquivalent:@""];

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];

    // Select all
    [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"General.SelectAll", nil, [NSBundle mainBundle], @"Select All", @"Select All menu item")
                     action:@selector(selectAll:) keyEquivalent:@""];

    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SendSelection", nil, [NSBundle mainBundle], @"Send Selection", @"Context menu item to send the selected text"), @selector(sendSelection:));
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.SaveSelectionAsSnippet", nil, [NSBundle mainBundle], @"Save Selection as Snippet", @"Context menu item to save the selection as a snippet"), @selector(saveSelectionAsSnippet:));

    // Clear buffer
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.ClearBuffer", nil, [NSBundle mainBundle], @"Clear Buffer", @"Context menu item to clear the buffer"), @selector(clearTextViewBuffer:));

    // Make note
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.AnnotateSelection", nil, [NSBundle mainBundle], @"Annotate Selection", @"Context menu item to annotate the selection"), @selector(addNote:));
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.RevealAnnotation", nil, [NSBundle mainBundle], @"Reveal Annotation", @"Context menu item to reveal an annotation"), @selector(showNotes:));

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];

    // Edit Session
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.EditSession", nil, [NSBundle mainBundle], @"Edit Session…", @"Context menu item to edit the session"), @selector(editTextViewSession:));

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];

    // Toggle broadcast
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.ToggleBroadcastingInput", nil, [NSBundle mainBundle], @"Toggle Broadcasting Input", @"Context menu item to toggle broadcasting input"), @selector(toggleBroadcastingInput:));

    // Lock pane
    {
        NSMenuItem *lockItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.LockPane", nil, [NSBundle mainBundle], @"Lock Pane", @"Context menu item to lock the pane")
                                                          action:@selector(toggleLock:)
                                                   keyEquivalent:@""];
        lockItem.target = self;
        lockItem.state = [self.delegate contextMenuIsLocked:self] ? NSControlStateValueOn : NSControlStateValueOff;
        [theMenu addItem:lockItem];
    }

    // Lock all panes in tab (with Option-key alternate)
    if ([self.delegate contextMenuCurrentTabHasMultipleSessions:self]) {
        BOOL allLocked = [self.delegate contextMenuAreAllPanesInTabLocked:self];
        BOOL anyLocked = [self.delegate contextMenuIsAnyPaneInTabLocked:self];

        // Primary item: shows contextual action based on current state
        // Alternate item: shows opposite action when Option is held (only if useful)
        if (allLocked) {
            // Primary: Unlock (since all are locked)
            // No alternate needed - Lock All would be a no-op
            NSMenuItem *unlockItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.UnlockAllPanesInTab", nil, [NSBundle mainBundle], @"Unlock All Panes in Tab", @"Context menu item to unlock all panes in the tab")
                                                                action:@selector(unlockAllInTab:)
                                                         keyEquivalent:@""];
            unlockItem.target = self;
            [theMenu addItem:unlockItem];
        } else {
            // Primary: Lock (since not all are locked)
            NSMenuItem *lockItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.LockAllPanesInTab", nil, [NSBundle mainBundle], @"Lock All Panes in Tab", @"Context menu item to lock all panes in the tab")
                                                              action:@selector(lockAllInTab:)
                                                       keyEquivalent:@""];
            lockItem.target = self;
            [theMenu addItem:lockItem];

            // Alternate: Unlock (Option-key) - only if at least one pane is locked
            if (anyLocked) {
                NSMenuItem *unlockItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.UnlockAllPanesInTab", nil, [NSBundle mainBundle], @"Unlock All Panes in Tab", @"Context menu item to unlock all panes in the tab")
                                                                    action:@selector(unlockAllInTab:)
                                                             keyEquivalent:@""];
                unlockItem.target = self;
                unlockItem.alternate = YES;
                unlockItem.keyEquivalentModifierMask = NSEventModifierFlagOption;
                [theMenu addItem:unlockItem];
            }
        }
    }

    if ([self.delegate contextMenuHasCoprocess:self]) {
        add(NSLocalizedStringWithDefaultValue(@"ContextMenu.StopCoprocess", nil, [NSBundle mainBundle], @"Stop Coprocess", @"Context menu item to stop the coprocess"), @selector(stopCoprocess:));
    }

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];

    // Close current pane
    add(NSLocalizedStringWithDefaultValue(@"General.Close", nil, [NSBundle mainBundle], @"Close", @"Close: used on buttons and menu items"), @selector(closeTextViewSession:));
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.Restart", nil, [NSBundle mainBundle], @"Restart", @"Context menu item to restart the session"), @selector(restartSession:));

    [self.delegate contextMenu:self amend:theMenu];

    // Separator
    [theMenu addItem:[NSMenuItem separatorItem]];
    add(NSLocalizedStringWithDefaultValue(@"ContextMenu.Bury", nil, [NSBundle mainBundle], @"Bury", @"Context menu item to bury the session"), @selector(bury:));

    // Terminal State
    [theMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *terminalState = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.TerminalState", nil, [NSBundle mainBundle], @"Terminal State", @"Context menu item that opens the Terminal State submenu") action:nil keyEquivalent:@""];
    terminalState.submenu = [[NSMenu alloc] initWithTitle:@"Terminal State"];

    struct {
        NSString *title;
        SEL action;
    } terminalStateDecls[] = {
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.AlternateScreen", nil, [NSBundle mainBundle], @"Alternate Screen", @"Terminal State submenu item"), @selector(terminalStateToggleAlternateScreen:) },
        { nil, nil },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.FocusReporting", nil, [NSBundle mainBundle], @"Focus Reporting", @"Terminal State submenu item"), @selector(terminalStateToggleFocusReporting:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.MouseReporting", nil, [NSBundle mainBundle], @"Mouse Reporting", @"Terminal State submenu item"), @selector(terminalStateToggleMouseReporting:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.PasteBracketing", nil, [NSBundle mainBundle], @"Paste Bracketing", @"Terminal State submenu item"), @selector(terminalStateTogglePasteBracketing:) },
        { nil, nil },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ApplicationCursor", nil, [NSBundle mainBundle], @"Application Cursor", @"Terminal State submenu item"), @selector(terminalStateToggleApplicationCursor:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ApplicationKeypad", nil, [NSBundle mainBundle], @"Application Keypad", @"Terminal State submenu item"), @selector(terminalStateToggleApplicationKeypad:) },
        { nil, nil },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.StandardKeyReportingMode", nil, [NSBundle mainBundle], @"Standard Key Reporting Mode", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ModifyOtherKeysMode1", nil, [NSBundle mainBundle], @"modifyOtherKeys Mode 1", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ModifyOtherKeysMode2", nil, [NSBundle mainBundle], @"modifyOtherKeys Mode 2", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.CSIuMode", nil, [NSBundle mainBundle], @"CSI u Mode", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.RawKeyReportingMode", nil, [NSBundle mainBundle], @"Raw Key Reporting Mode", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { nil, nil },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.DisambiguateEscape", nil, [NSBundle mainBundle], @"Disambiguate Escape", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ReportAllEventTypes", nil, [NSBundle mainBundle], @"Report All Event Types", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ReportAlternateKeys", nil, [NSBundle mainBundle], @"Report Alternate Keys", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ReportAllKeysAsEscapeCodes", nil, [NSBundle mainBundle], @"Report All Keys as Escape Codes", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.ReportAssociatedText", nil, [NSBundle mainBundle], @"Report Associated Text", @"Terminal State submenu item"), @selector(terminalToggleKeyboardMode:) },
        { nil, nil },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.LiteralControls", nil, [NSBundle mainBundle], @"Literal Controls", @"Terminal State submenu item"), @selector(terminalStateToggleLiteralMode:)},
        { nil, nil },
        { NSLocalizedStringWithDefaultValue(@"ContextMenu.EmulationLevel", nil, [NSBundle mainBundle], @"Emulation Level", @"Terminal State submenu item that opens the emulation level submenu"), nil }
    };
    NSInteger j = 1;
    for (size_t i = 0; i < sizeof(terminalStateDecls) / sizeof(*terminalStateDecls); i++) {
        if (!terminalStateDecls[i].title) {
            [terminalState.submenu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSMenuItem *item = [terminalState.submenu addItemWithTitle:terminalStateDecls[i].title
                                                            action:terminalStateDecls[i].action
                                                     keyEquivalent:@""];
        item.tag = j;
        j += 1;
        item.state = [self.delegate contextMenu:self terminalStateForMenuItem:item];
    }

    NSMenuItem *levelItem = terminalState.submenu.itemArray.lastObject;
    NSMenu *levelMenu = [[NSMenu alloc] init];
    levelItem.submenu = levelMenu;

    struct {
        NSString *title;
        SEL action;
    } emulationLevelDecls[] = {
        { @"VT100", @selector(terminalStateSetEmulationLevel:) },
        { @"VT200", @selector(terminalStateSetEmulationLevel:) },
        { @"VT300", @selector(terminalStateSetEmulationLevel:) },
        { @"VT400", @selector(terminalStateSetEmulationLevel:) },
        { @"VT500", @selector(terminalStateSetEmulationLevel:) },
    };
    j = 100;
    for (size_t i = 0; i < sizeof(emulationLevelDecls) / sizeof(*emulationLevelDecls); i++) {
        if (!emulationLevelDecls[i].title) {
            [levelMenu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSMenuItem *item = [levelMenu addItemWithTitle:emulationLevelDecls[i].title
                                                action:emulationLevelDecls[i].action
                                         keyEquivalent:@""];
        item.tag = j;
        j += 100;
        item.state = [self.delegate contextMenu:self terminalStateForMenuItem:item];
    }

    [theMenu addItem:terminalState];

    [self.delegate contextMenu:self addContextMenuItems:theMenu];

    [self addMainMenuIfNeededTo:theMenu];

    return theMenu;
}

- (void)addMainMenuIfNeededTo:(NSMenu *)menu {
    if (![[iTermApplication sharedApplication] isUIElement]) {
        return;
    }
    NSMenuItem *mainMenuItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.MainMenu", nil, [NSBundle mainBundle], @"Main Menu", @"Context menu item that contains a copy of the main menu") action:nil keyEquivalent:@""];
    NSMenu *copyOfMainMenu = [[NSMenu alloc] init];
    for (NSMenuItem *mainMenuItem in NSApp.mainMenu.itemArray) {
        [self addCopyOfItem:mainMenuItem to:copyOfMainMenu];
    }
    mainMenuItem.submenu = copyOfMainMenu;
    [menu insertItem:mainMenuItem atIndex:0];
    [menu insertItem:[NSMenuItem separatorItem] atIndex:1];
}

- (void)addCopyOfItem:(NSMenuItem *)item to:(NSMenu *)menu {
    [menu addItem:[item copy]];
}

- (SEL)selectorForSmartSelectionAction:(NSDictionary *)action {
    NSDictionary<NSNumber *, NSString *> *dictionary = [self smartSelectionActionSelectorDictionary];
    ContextMenuActions contextMenuAction = [ContextMenuActionPrefsController actionForActionDict:action];
    return NSSelectorFromString(dictionary[@(contextMenuAction)]);
}

- (BOOL)addCustomActionsToMenu:(NSMenu *)theMenu matchingText:(NSString *)textWindow line:(int)line {
    BOOL didAdd = NO;
    NSArray *rulesArray = [self.delegate contextMenuSmartSelectionRules:self] ?: [SmartSelectionController defaultRules];
    const int numRules = [rulesArray count];

    DLog(@"Looking for custom actions. Evaluating smart selection rules…");
    DLog(@"text window is: %@", textWindow);
    for (int j = 0; j < numRules; j++) {
        NSDictionary *rule = [rulesArray objectAtIndex:j];
        NSArray *actions = [SmartSelectionController actionsInRule:rule];
        if (!actions.count) {
            DLog(@"Skipping rule with no actions:\n%@", rule);
            continue;
        }

        DLog(@"Evaluating rule:\n%@", rule);
        NSString *regex = [SmartSelectionController regexInRule:rule];
        if (!regex) {
            DLog(@"Skipping rule with no regex:\n%@", rule);
            continue;
        }
        for (int i = 0; i <= textWindow.length; i++) {
            NSString *substring = [textWindow substringWithRange:NSMakeRange(i, [textWindow length] - i)];
            NSError *regexError = nil;
            NSArray *components = [substring captureComponentsMatchedByRegex:regex
                                                                     options:0
                                                                       range:NSMakeRange(0, [substring length])
                                                                       error:&regexError];
            if (components.count) {
                DLog(@"Components for %@ are %@", regex, components);
                for (NSDictionary *action in actions) {
                    SEL mySelector = [self selectorForSmartSelectionAction:action];
                    NSString *workingDirectory = [self.delegate contextMenu:self workingDirectoryOnLine:line];
                    id<VT100RemoteHostReading> remoteHost = [self.delegate contextMenu:self remoteHostOnLine:line];
                    NSString *theTitle =
                        [ContextMenuActionPrefsController titleForActionDict:action
                                                       withCaptureComponents:components
                                                            workingDirectory:workingDirectory
                                                                  remoteHost:remoteHost];

                    NSMenuItem *theItem = [[NSMenuItem alloc] initWithTitle:theTitle
                                                                     action:mySelector
                                                              keyEquivalent:@""];
                    NSDictionary *dict = [@{ iTermSmartSelectionActionContextKeyAction: action,
                                             iTermSmartSelectionActionContextKeyComponents: components,
                                             iTermSmartSelectionActionContextKeyWorkingDirectory: workingDirectory ?: [NSNull null],
                                             iTermSmartSelectionActionContextKeyRemoteHost: (id)remoteHost ?: (id)[NSNull null]} dictionaryByRemovingNullValues];
                    [theItem setRepresentedObject:dict];
                    [theItem setTarget:self];
                    [theMenu addItem:theItem];
                    didAdd = YES;
                }
                break;
            }
        }
    }
    return didAdd;
}

- (BOOL)addAPIProvidedMenuItems:(NSMenu *)theMenu {
    NSArray<ITMRPCRegistrationRequest *> *reqs = [iTermAPIHelper contextMenuProviderRegistrationRequests];
    if (reqs.count == 0) {
        return NO;
    }
    NSArray<NSMenuItem *> *items = [iTermTextViewContextMenuHelper menuItemsForAPIRegistrationRequests:reqs
                                                                                                 scope:[self.delegate contextMenuSessionScope:self]
                                                                                                target:self
                                                                                                action:@selector(apiMenuItem:)];
    if (items.count == 0) {
        return NO;
    }
    [theMenu addItem:[NSMenuItem separatorItem]];
    for (NSMenuItem *item in items) {
        [theMenu addItem:item];
    }
    return YES;
}

+ (NSArray<NSMenuItem *> *)menuItemsForAPIRegistrationRequests:(NSArray<ITMRPCRegistrationRequest *> *)reqs
                                                         scope:(iTermVariableScope *)scope
                                                        target:(id)target
                                                        action:(SEL)action {
    NSMutableArray<NSMenuItem *> *topLevelItems = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMenuItem *> *submenuItems = [NSMutableDictionary dictionary];
    // reqs is sorted by display name, so items within each submenu are too.
    for (ITMRPCRegistrationRequest *req in reqs) {
        if (![self apiContextMenuItemIsVisible:req scope:scope]) {
            continue;
        }
        NSMenuItem *theItem = [[NSMenuItem alloc] initWithTitle:req.contextMenuAttributes.displayName
                                                         action:action
                                                  keyEquivalent:@""];
        theItem.representedObject = req.contextMenuAttributes.uniqueIdentifier;
        theItem.target = target;

        NSString *submenuTitle = req.contextMenuAttributes.submenu;
        if (submenuTitle.length == 0) {
            [topLevelItems addObject:theItem];
            continue;
        }
        NSMenuItem *parent = submenuItems[submenuTitle];
        if (!parent) {
            parent = [[NSMenuItem alloc] initWithTitle:submenuTitle action:nil keyEquivalent:@""];
            parent.submenu = [[NSMenu alloc] initWithTitle:submenuTitle];
            submenuItems[submenuTitle] = parent;
            [topLevelItems addObject:parent];
        }
        [parent.submenu addItem:theItem];
    }
    [topLevelItems sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSMenuItem *lhs, NSMenuItem *rhs) {
        return [lhs.title localizedCaseInsensitiveCompare:rhs.title];
    }];
    return topLevelItems;
}

// Evaluated synchronously so that opening the menu never waits on a script.
// Registration rejects expressions that call functions, so none of them need
// an RPC. A missing variable or an evaluation error hides the item. Only a
// true or nonzero number shows it. Strings (including "1", which is what a
// user variable set from the shell holds) hide it, matching the expression
// language's truthiness rules. Scripts should write `user.flag == 1`, which
// converts numeric strings.
+ (BOOL)apiContextMenuItemIsVisible:(ITMRPCRegistrationRequest *)req
                              scope:(iTermVariableScope *)scope {
    NSString *expression = req.contextMenuAttributes.visibleWhen;
    if (expression.length == 0) {
        return YES;
    }
    if (!scope) {
        return NO;
    }
    iTermExpressionEvaluator *evaluator = [[iTermExpressionEvaluator alloc] initWithExpressionString:expression
                                                                                               scope:scope];
    __block BOOL visible = NO;
    [evaluator evaluateWithTimeout:0
                sideEffectsAllowed:NO
                        completion:^(iTermExpressionEvaluator *evaluator) {
        if (evaluator.error) {
            DLog(@"visible_when %@ for %@ failed: %@", expression, req.contextMenuAttributes.uniqueIdentifier, evaluator.error);
            return;
        }
        NSNumber *number = [NSNumber castFrom:evaluator.value];
        if (!number) {
            DLog(@"visible_when %@ for %@ evaluated to non-number %@; hiding", expression, req.contextMenuAttributes.uniqueIdentifier, evaluator.value);
        }
        visible = number.boolValue;
    }];
    return visible;
}

- (NSMenu *)menuForMark:(id<VT100ScreenMarkReading>)mark directory:(NSString *)directory {
    NSMenu *theMenu;

    // Allocate a menu
    theMenu = [[NSMenu alloc] initWithTitle:@"Contextual Menu"];

    NSMenuItem *theItem = [[NSMenuItem alloc] init];
    theItem.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ContextMenu.CommandFormat", nil, [NSBundle mainBundle], @"Command: %@", @"Menu item showing the command. %@ is the command."), mark.firstLineOfCommand];
    [theMenu addItem:theItem];

    if (directory) {
        theItem = [[NSMenuItem alloc] init];
        theItem.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ContextMenu.DirectoryFormat", nil, [NSBundle mainBundle], @"Directory: %@", @"Menu item showing the directory. %@ is the directory."), directory];
        [theMenu addItem:theItem];
    }

    theItem = [[NSMenuItem alloc] init];
    theItem.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ContextMenu.ReturnCodeFormat", nil, [NSBundle mainBundle], @"Return code: %d", @"Menu item showing the command's return code. %d is the code."), mark.code];
    [theMenu addItem:theItem];

    if (mark.startDate) {
        theItem = [[NSMenuItem alloc] init];
        NSTimeInterval runningTime;
        if (mark.endDate) {
            runningTime = [mark.endDate timeIntervalSinceDate:mark.startDate];
        } else {
            runningTime = -[mark.startDate timeIntervalSinceNow];
        }
        int hours = runningTime / 3600;
        int minutes = ((int)runningTime % 3600) / 60;
        int seconds = (int)runningTime % 60;
        int millis = (int) ((runningTime - floor(runningTime)) * 1000);
        if (hours > 0) {
            theItem.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ContextMenu.RunningTimeHoursFormat", nil, [NSBundle mainBundle], @"Running time: %1$d:%2$02d:%3$02d", @"Menu item showing running time as hours:minutes:seconds."),
                             hours, minutes, seconds];
        } else {
            theItem.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ContextMenu.RunningTimeFormat", nil, [NSBundle mainBundle], @"Running time: %1$d:%2$02d.%3$03d", @"Menu item showing running time as minutes:seconds.milliseconds."),
                             minutes, seconds, millis];
        }
        [theMenu addItem:theItem];
    }

    [theMenu addItem:[NSMenuItem separatorItem]];

    theItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.ReRunCommand", nil, [NSBundle mainBundle], @"Re-run Command", @"Menu item to re-run a command")
                                         action:@selector(reRunCommand:)
                                  keyEquivalent:@""];
    theItem.target = self;
    [theItem setRepresentedObject:mark.fullCommand];
    [theMenu addItem:theItem];

    theItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ContextMenu.SelectCommandOutput", nil, [NSBundle mainBundle], @"Select Command Output", @"Menu item to select a command's output")
                                         action:@selector(selectCommandOutput:)
                                  keyEquivalent:@""];
    theItem.target = self;
    [theItem setRepresentedObject:mark];
    [theMenu addItem:theItem];

    return theMenu;
}

#pragma mark - Context Menu Actions

- (void)foldCommandMark:(NSMenuItem *)sender {
    [self.delegate contextMenuFoldMark:sender.representedObject];
}

- (void)unfoldMark:(NSMenuItem *)sender {
    [self.delegate contextMenuUnfoldMark:sender.representedObject];
}

- (void)removeNamedMark:(id)sender {
    id<VT100ScreenMarkReading> mark = [sender representedObject];
    RLog(@"Remove named mark %@", RLogRedact(mark, mark.redactedDescription));
    if (mark.name) {
        [_delegate contextMenu:self removeNamedMark:mark];
    }
}

- (void)revealCommandInfo:(id)sender {
    id<VT100ScreenMarkReading> mark = [sender representedObject];
    RLog(@"Reveal command info %@", RLogRedact(mark, mark.redactedDescription));
    if (!mark || ![mark conformsToProtocol:@protocol(VT100ScreenMarkReading)]) {
        DLog(@"Bogus");
        return;
    }
    [_delegate contextMenu:self showCommandInfoForMark:mark];
}

- (void)contextMenuActionOpenFile:(id)sender {
    DLog(@"Open file: '%@'", [sender representedObject]);
    NSDictionary *dict = [sender representedObject];
    [self evaluateCustomActionDictionary:dict completion:^(NSString *value) {
        if (!value) {
            return;
        }
        [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:[value stringByExpandingTildeInPath]]];
    }];
}

- (void)contextMenuActionOpenURL:(id)sender {
    [self evaluateCustomActionDictionary:[sender representedObject] completion:^(NSString *value) {
        if (!value) {
            return;
        }
        NSURL *url = [NSURL URLWithUserSuppliedString:value];
        if (url) {
            DLog(@"Open URL: %@", [sender representedObject]);
            [[NSWorkspace sharedWorkspace] openURL:url];
        } else {
            DLog(@"%@ is not a URL", [sender representedObject]);
        }
    }];
}

- (void)contextMenuActionRunCommand:(id)sender {
    [self evaluateCustomActionDictionary:[sender representedObject] completion:^(NSString *value) {
        DLog(@"Run command: %@", value);
        if (!value) {
            return;
        }
        [self runCommand:value];
    }];
}

- (void)contextMenuActionRunCommandInWindow:(id)sender {
    [self evaluateCustomActionDictionary:[sender representedObject] completion:^(NSString *value) {
        DLog(@"Run command: %@", value);
        if (!value) {
            return;
        }
        [self.delegate contextMenu:self runCommandInWindow:value];
    }];
}

- (void)contextMenuActionCopy:(id)sender {
    DLog(@"Copy");
    URLAction *action = [URLAction castFrom:sender];
    NSDictionary *dict = [NSDictionary castFrom:[sender representedObject]];
    NSDictionary *actionDict = dict[iTermSmartSelectionActionContextKeyAction];
    if (action && [[ContextMenuActionPrefsController parameterInActionDict:actionDict] length] == 0) {
        // Preserve the historical cmd-click behavior of copying the matched
        // range so that the user's copy-with-styles preference is honored.
        // Selections are logical, so copy the logical range.
        [self.delegate contextMenu:self copyRangeAccordingToUserPreferences:action.logicalRange];
        return;
    }
    [self evaluateCustomActionDictionary:[sender representedObject] completion:^(NSString *value) {
        DLog(@"Copy text: %@", value);
        if (!value) {
            return;
        }
        [self.delegate contextMenu:self copyText:value];
    }];
}

- (void)runCommand:(NSString *)command {
    [self.delegate contextMenu:self runCommandInBackground:command];
}

- (void)contextMenuActionRunCoprocess:(id)sender {
    [self evaluateCustomActionDictionary:[sender representedObject] completion:^(NSString *value) {
        DLog(@"Run coprocess: %@", value);
        if (!value) {
            return;
        }
        [self.delegate contextMenu:self runCoprocess:value];
    }];
}

- (void)contextMenuActionSendText:(id)sender {
    [self evaluateCustomActionDictionary:[sender representedObject] completion:^(NSString *value) {
        DLog(@"Send text: %@", value);
        if (!value) {
            return;
        }
        [self.delegate contextMenu:self insertText:value];
    }];
}

- (BOOL)smartSelectionActionsShouldUseInterpolatedStrings {
    return [self.delegate contextMenuSmartSelectionActionsShouldUseInterpolatedStrings:self];
}

- (void)evaluateCustomActionDictionary:(NSDictionary *)dict completion:(void (^)(NSString * _Nullable))completion {
    NSDictionary *action = dict[iTermSmartSelectionActionContextKeyAction];
    NSArray *components = dict[iTermSmartSelectionActionContextKeyComponents];
    NSString *workingDirectory = [dict[iTermSmartSelectionActionContextKeyWorkingDirectory] nilIfNull];
    id<VT100RemoteHostReading> remoteHost = [dict[iTermSmartSelectionActionContextKeyRemoteHost] nilIfNull];

    iTermVariableScope *myScope = [[self.delegate contextMenuSessionScope:self] copy];
    [myScope setValue:workingDirectory forVariableNamed:iTermVariableKeySessionPath];
    [myScope setValue:remoteHost.hostname forVariableNamed:iTermVariableKeySessionHostname];
    [myScope setValue:remoteHost.username forVariableNamed:iTermVariableKeySessionUsername];
    [ContextMenuActionPrefsController computeParameterForActionDict:action
                                              withCaptureComponents:components
                                                   useInterpolation:[self smartSelectionActionsShouldUseInterpolatedStrings]
                                                              scope:myScope
                                                              owner:[self.delegate contextMenuOwner:self]
                                                         completion:completion];
}

- (NSString *)evaluateCustomActionDictionary:(NSDictionary *)dict {
    NSDictionary *action = dict[iTermSmartSelectionActionContextKeyAction];
    NSArray *components = dict[iTermSmartSelectionActionContextKeyComponents];
    NSString *workingDirectory = [dict[iTermSmartSelectionActionContextKeyWorkingDirectory] nilIfNull];
    id<VT100RemoteHostReading> remoteHost = [dict[iTermSmartSelectionActionContextKeyRemoteHost] nilIfNull];

    iTermVariableScope *myScope = [[self.delegate contextMenuSessionScope:self] copy];
    [myScope setValue:workingDirectory forVariableNamed:iTermVariableKeySessionPath];
    [myScope setValue:remoteHost.hostname forVariableNamed:iTermVariableKeySessionHostname];
    [myScope setValue:remoteHost.username forVariableNamed:iTermVariableKeySessionUsername];
    return [ContextMenuActionPrefsController computeParameterForActionDict:action
                                              withCaptureComponents:components
                                                   useInterpolation:[self smartSelectionActionsShouldUseInterpolatedStrings]
                                                              scope:myScope
                                                              owner:[self.delegate contextMenuOwner:self]];
}

- (void)downloadWithSCP:(id)sender {
    iTermSelection *selection = [self.delegate contextMenuSelection:self];
    if (![selection hasSelection]) {
        return;
    }
    NSString *selectedText = [[self.delegate contextMenuSelectedText:self capped:0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray *parts = [selectedText componentsSeparatedByString:@"\n"];
    if (parts.count != 1) {
        return;
    }
    [self.delegate contextMenu:self
        withRelativeCoordRange:selection.lastAbsRange.coordRange
                         block:^(VT100GridCoordRange coordRange) {
        SCPPath *scpPath = [self.delegate contextMenu:self scpPathForFile:parts[0] onLine:coordRange.start.y];
        [_urlActionHelper downloadFileAtSecureCopyPath:scpPath displayName:selectedText locationInView:coordRange];
    }];
}

- (void)browse:(id)sender {
    [_urlActionHelper findUrlInString:[self.delegate contextMenuSelectedText:self capped:0]
                  andOpenInBackground:NO
                                style:iTermOpenStyleTab
                       guessingScheme:YES];
}

- (void)openURLInVerticalSplitPane:(id)sender {
    [_urlActionHelper findUrlInString:[self.delegate contextMenuSelectedText:self capped:0]
                  andOpenInBackground:NO
                                style:iTermOpenStyleVerticalSplit
                       guessingScheme:YES];
}

- (void)openURLInHorizontalSplitPane:(id)sender {
    [_urlActionHelper findUrlInString:[self.delegate contextMenuSelectedText:self capped:0]
                  andOpenInBackground:NO
                                style:iTermOpenStyleHorizontalSplit
                       guessingScheme:YES];
}

- (void)openURLInFloatingPane:(id)sender {
    [_urlActionHelper findUrlInString:[self.delegate contextMenuSelectedText:self capped:0]
                  andOpenInBackground:NO
                                style:iTermOpenStyleFloatingPane
                       guessingScheme:YES];
}

- (void)quickLook:(id)sender {
    NSString *string = [self.delegate contextMenuSelectedText:self capped:0];
    NSURL *url = [NSURL URLWithUserSuppliedString:string];
    if (!url) {
        return;
    }
    [self.delegate contextMenuHandleQuickLook:self
                                          url:url
                             windowCoordinate:NSApp.currentEvent.locationInWindow];
}

- (void)searchInBrowser:(id)sender {
    NSURL *url = [NSURL urlByReplacingFormatSpecifier:@"%@"
                                             inString:[iTermAdvancedSettingsModel searchCommand]
                                            withValue:[self.delegate contextMenuSelectedText:self capped:0]];
    [_urlActionHelper findUrlInString:url.absoluteString
                  andOpenInBackground:NO
                                style:iTermOpenStyleTab
                       guessingScheme:NO];
}

- (void)addTrigger:(id)sender {
    [self.delegate contextMenu:self addTrigger:[self.delegate contextMenuSelectedText:self capped:0]];
}

- (void)mail:(id)sender {
    NSString *mailto;

    NSString *selectedText = [self.delegate contextMenuSelectedText:self capped:0];
    if ([selectedText hasPrefix:@"mailto:"]) {
        mailto = [selectedText copy];
    } else {
        mailto = [NSString stringWithFormat:@"mailto:%@", selectedText];
    }

    NSURL *url = [NSURL URLWithUserSuppliedString:mailto];
    [self.delegate contextMenu:self openURL:url];
}

- (void)splitTextViewVertically:(id)sender {
    [self.delegate contextMenuSplitVertically:self];
}

- (void)splitTextViewHorizontally:(id)sender {
    [self.delegate contextMenuSplitHorizontally:self];
}

- (void)movePane:(id)sender {
    [self.delegate contextMenuMovePane:self];
}

- (void)copyLinkAddress:(id)sender {
    [self.delegate contextMenu:self copyURL:[sender representedObject]];
}

- (void)copyDetectedURL:(id)sender {
    NSURL *url = [NSURL castFrom:[sender representedObject]];
    if (!url) {
        return;
    }
    [self.delegate contextMenu:self copyURL:url];
}

- (void)copyString:(id)sender {
    NSMenuItem *item = sender;
    [self.delegate contextMenu:self copy:item.representedObject];
}

- (void)copyData:(id)sender {
    NSMenuItem *item = sender;
    [self.delegate contextMenu:self copy:item.representedObject];
}

- (void)replaceWithPrettyJSON:(id)sender {
    NSMenuItem *item = sender;
    [self.delegate contextMenu:self replaceSelectionWith:item.representedObject];
}

- (void)replaceWithBase64Decoded:(id)sender {
    NSMenuItem *item = sender;
    [self.delegate contextMenu:self replaceSelectionWith:item.representedObject];
}

- (void)replaceWithBase64Encoded:(id)sender {
    NSMenuItem *item = sender;
    [self.delegate contextMenu:self replaceSelectionWith:item.representedObject];
}

- (void)swapSessions:(id)sender {
    [self.delegate contextMenuSwapSessions:self];
}

- (void)dockFloatingPaneFromContextMenu:(id)sender {
    [self.delegate contextMenuDockFloatingPane:self];
}

- (void)moveSessionToFloatingPaneFromContextMenu:(id)sender {
    [self.delegate contextMenuFloatPane:self];
}

- (void)bringFloatingPaneToFrontFromContextMenu:(id)sender {
    [self.delegate contextMenu:self raiseFloatingPaneToFront:YES];
}

- (void)sendFloatingPaneToBackFromContextMenu:(id)sender {
    [self.delegate contextMenu:self raiseFloatingPaneToFront:NO];
}

- (void)sendSelection:(id)sender {
    iTermSelection *selection = [self.delegate contextMenuSelection:self];
    if (!selection.hasSelection) {
        return;
    }
    [self.delegate contextMenuSendSelectedText:self];
}

- (void)saveSelectionAsSnippet:(id)sender {
    iTermSelection *selection = [self.delegate contextMenuSelection:self];
    if (!selection.hasSelection) {
        return;
    }
    [self.delegate contextMenuSaveSelectionAsSnippet:self];
}

- (void)clearTextViewBuffer:(id)sender {
    [self.delegate contextMenuClearBuffer:self];
}

- (void)addNote:(id)sender {
    [self.delegate contextMenuAddAnnotation:self];
}

- (void)showNotes:(id)sender {
    [self.delegate contextMenuRevealAnnotations:self at:_validationClickPoint];
}

- (void)editTextViewSession:(id)sender {
    [self.delegate contextMenuEditSession:self];
}

- (void)toggleBroadcastingInput:(id)sender {
    [self.delegate contextMenuToggleBroadcastingInput:self];
}

- (void)toggleLock:(id)sender {
    [self.delegate contextMenuToggleLock:self];
}

- (void)lockAllInTab:(id)sender {
    [self.delegate contextMenuLockAllInTab:self];
}

- (void)unlockAllInTab:(id)sender {
    [self.delegate contextMenuUnlockAllInTab:self];
}

- (void)stopCoprocess:(id)sender {
    [self.delegate contextMenuStopCoprocess:self];
}

- (void)closeTextViewSession:(id)sender {
    [self.delegate contextMenuCloseSession:self];
}

- (void)restartSession:(id)sender {
    RLog(@"restartSession");
    [self.delegate contextMenuRestartSession:self];
}

- (void)bury:(id)sender {
    [self.delegate contextMenuBurySession:self];
}

- (void)reRunCommand:(id)sender {
    NSString *command = [sender representedObject];
    [self.delegate contextMenu:self insertText:[command stringByAppendingString:@"\n"]];
}

- (void)selectCommandOutput:(id)sender {
    id<VT100ScreenMarkReading> mark = [sender representedObject];
    [self selectOutputOfCommandMark:mark];
}

- (void)selectOutputOfCommandMark:(id<VT100ScreenMarkReading>)mark {
    VT100GridCoordRange range = [self.delegate contextMenu:self rangeOfOutputForCommandMark:mark];
    if (range.start.x == -1) {
        RLog(@"Beep: can't select output");
        NSBeep();
        return;
    }
    const long long overflow = [self.delegate contextMenuTotalScrollbackOverflow:self];
    VT100GridAbsCoordRange absRange = VT100GridAbsCoordRangeFromCoordRange(range, overflow);
    iTermSelection *selection = [self.delegate contextMenuSelection:self];
    // absRange is LOGICAL. Commit it as a logical selection rather than driving a
    // character-mode live selection, which with bidi on would treat it as visual
    // columns and mis-select on right-to-left output lines. Matches
    // -[PTYTextView selectLastCommandOutput].
    [selection setSelectedLogicalRange:VT100GridAbsWindowedRangeMake(absRange, 0, 0)
                                  mode:kiTermSelectionModeCharacter];

    if ([iTermPreferences boolForKey:kPreferenceKeySelectionCopiesText]) {
        [self.delegate contextMenuCopySelectionAccordingToUserPreferences:self];
    }
}

- (void)saveImageAs:(NSMenuItem *)item {
    [self.delegate contextMenu:self saveImage:item.representedObject];
}

- (void)copyImage:(NSMenuItem *)item {
    [self.delegate contextMenu:self copyImage:item.representedObject];
}

- (void)openImage:(NSMenuItem *)item {
    [self.delegate contextMenu:self openImage:item.representedObject];
}

- (void)inspectImage:(NSMenuItem *)item {
    [self.delegate contextMenu:self inspectImage:item.representedObject];
}

- (void)togglePauseAnimatingImage:(NSMenuItem *)item {
    [self.delegate contextMenu:self toggleAnimationOfImage:item.representedObject];
}

- (void)apiMenuItem:(NSMenuItem *)item {
    NSString *identifier = item.representedObject;
    NSArray<ITMRPCRegistrationRequest *> *reqs = [iTermAPIHelper contextMenuProviderRegistrationRequests];
    for (ITMRPCRegistrationRequest *req in reqs) {
        if (![req.contextMenuAttributes.uniqueIdentifier isEqualToString:identifier]) {
            continue;
        }
        NSString *invocation = [self invocationForAPIRegistrationRequest:req];
        [iTermScriptFunctionCall callFunction:invocation
                                      timeout:req.hasTimeout ? req.timeout : 30
                           sideEffectsAllowed:YES
                                        scope:[self.delegate contextMenuSessionScope:self]
                                   retainSelf:YES
                                   completion:^(id value, NSError *error, NSSet<NSString *> *missingFunctions) {
            if (error) {
                [self.delegate contextMenu:self invocation:invocation failedWithError:error forMenuItem:item.title];
            }
        }];
        return;
    }
}

#pragma mark - API

- (NSString *)invocationForAPIRegistrationRequest:(ITMRPCRegistrationRequest *)req {
    NSArray<ITMRPCRegistrationRequest_RPCArgument *> *defaults = req.defaultsArray ?: @[];
    return [iTermAPIHelper invocationWithFullyQualifiedName:req.it_fullyQualifiedName
                                                   defaults:defaults];
}

#pragma mark - Title Bar Menu

- (NSMenu *)titleBarMenu {
    _validationClickPoint = VT100GridCoordMake(-1, -1);
    NSMenu *menu = [self menuAtCoord:VT100GridCoordMake(-1, -1)];
    [self applyWindowAppearanceToMenu:menu];
    return menu;
}

#pragma mark - NSMenuDelegate

- (void)menuDidClose:(NSMenu *)menu {
    _savedSelectedText = nil;
}

@end

