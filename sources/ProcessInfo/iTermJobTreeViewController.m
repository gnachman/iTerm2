//
//  iTermJobTreeViewController.m
//  iTerm2
//
//  Created by George Nachman on 1/18/19.
//

#import "iTermJobTreeViewController.h"
#import "SFSymbolEnum/SFSymbolEnum.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermGraphicSource.h"
#import "iTermLSOF.h"
#import "iTermProcessCache.h"
#import "iTermWarning.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSFont+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSTableView+iTerm.h"
#import "NSTextField+iTerm.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@protocol iTermJobTreeOutlineViewDelegate <NSOutlineViewDelegate>
// Sent when the user presses space with a row selected. Hosts use this to toggle
// the per-job info popover.
- (void)jobTreeOutlineViewToggleInfoPopover:(NSOutlineView *)outlineView;
@end

// An outline view that turns the space bar into a request to show the info
// popover for the selected job. Everything else falls through to NSOutlineView
// (including type-select for other keys).
@interface iTermJobTreeOutlineView : NSOutlineView
@end

@implementation iTermJobTreeOutlineView
- (void)keyDown:(NSEvent *)event {
    if (self.selectedRow >= 0 &&
        [event.charactersIgnoringModifiers isEqualToString:@" "]) {
        id delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(jobTreeOutlineViewToggleInfoPopover:)]) {
            [delegate jobTreeOutlineViewToggleInfoPopover:self];
            return;
        }
    }
    [super keyDown:event];
}
@end

static const int kDefaultSignal = 9;
static int gSignalsToList[] = {
     1, // SIGHUP
     2, // SIGINTR
     3, // SIGQUIT
     6, // SIGABRT
     9, // SIGKILL
    15, // SIGTERM
};

@interface iTermJobTreeTextTableCellView: NSTableCellView
+ (instancetype)viewWithString:(NSString *)string font:(NSFont *)font from:(NSTableView *)tableView owner:(id)owner;
// Re-renders SF Symbol attachments tagged with iTermDynamicProfileSymbolName so
// they tint correctly for the current selection state and appearance. Call after
// changing the text field's attributed value.
- (void)it_updateDynamicSymbolTint;
@end

@interface iTermJobTreeImageTableCellView: iTermJobTreeTextTableCellView
+ (instancetype)viewWithString:(NSString *)string image:(NSImage *)image font:(NSFont *)font from:(NSTableView *)tableView owner:(id)owner;
@end

@interface SignalPicker : NSComboBox <NSComboBoxDataSource>
- (BOOL)isValid;

@end

@implementation SignalPicker

+ (NSArray *)signalNames {
    // Localization unneeded
    return @[[NSNull null], @"HUP",  @"INT",  @"QUIT",
             @"ILL",   @"TRAP", @"ABRT",   @"EMT",
             @"FPE",   @"KILL", @"BUS",    @"SEGV",
             @"SYS",   @"PIPE", @"ALRM",   @"TERM",
             @"URG",   @"STOP", @"TSTP",   @"CONT",
             @"CHLD",  @"TTIN", @"TTOU",   @"IO",
             @"XCPU",  @"XFSZ", @"VTALRM", @"PROF",
             @"WINCH", @"INFO", @"USR1",   @"USR2"];
}

+ (int)signalForName:(NSString*)signalName {
    signalName = [[signalName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if ([signalName hasPrefix:@"SIG"]) {
        signalName = [signalName substringFromIndex:3];
    }
    int x = [signalName intValue];
    if (x > 0 && x < [[self signalNames] count]) {
        return x;
    }

    NSArray *signalNames = [self signalNames];
    NSUInteger index = [signalNames indexOfObject:signalName];
    if (index == NSNotFound) {
        return -1;
    } else {
        return index;
    }
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (void)commonInit {
    [self setIntValue:kDefaultSignal];
    [self setUsesDataSource:YES];
    [self setCompletes:YES];
    [self setDataSource:self];
}

- (int)intValue {
    int x = [[self class] signalForName:[self stringValue]];
    return x == -1 ? kDefaultSignal : x;
}

- (void)setIntValue:(int)i {
    NSArray *signalNames = [[self class] signalNames];
    if (i <= 0 || i >= [signalNames count]) {
        i = kDefaultSignal;
    }
    [self setStringValue:signalNames[i]];
    [self setToolTip:[NSString stringWithFormat:@"SIG%@ (%d)", signalNames[i], i]];
}

- (BOOL)isValid {
    return [[self class] signalForName:[self stringValue]] != -1;
}

- (void)textDidEndEditing:(NSNotification *)aNotification {
    [self setIntValue:[self intValue]];
    id<NSComboBoxDelegate> comboBoxDelegate = (id<NSComboBoxDelegate>)[self delegate];
    [comboBoxDelegate comboBoxSelectionIsChanging:[NSNotification notificationWithName:NSComboBoxSelectionIsChangingNotification
                                                                                object:nil]];
}

- (void)textDidChange:(NSNotification *)notification {
    id<NSComboBoxDelegate> comboBoxDelegate = (id<NSComboBoxDelegate>)[self delegate];
    [comboBoxDelegate comboBoxSelectionIsChanging:[NSNotification notificationWithName:NSComboBoxSelectionIsChangingNotification
                                                                                object:nil]];
}

- (void)sizeToFit {
    NSRect frame = self.frame;
    frame.size.width = 70;  // Just wide enough for the widest signal name.
    self.frame = frame;
}

- (NSInteger)numberOfItemsInComboBox:(NSComboBox *)aComboBox {
    return sizeof(gSignalsToList) / sizeof(gSignalsToList[0]);
}

- (id)comboBox:(NSComboBox *)aComboBox objectValueForItemAtIndex:(NSInteger)index {
    NSArray *signalNames = [[self class] signalNames];
    return signalNames[gSignalsToList[index]];
}

- (NSUInteger)comboBox:(NSComboBox *)aComboBox indexOfItemWithStringValue:(NSString *)aString {
    if ([aString intValue] > 0) {
        return NSNotFound;  // Without this, "1", "2", and "3" get replaced immediately!
    }

    int sig = [[self class] signalForName:aString];
    for (int i = 0; i < sizeof(gSignalsToList) / sizeof(gSignalsToList[0]); i++) {
        if (gSignalsToList[i] == sig) {
            return i;
        }
    }
    return NSNotFound;
}

- (NSString *)comboBox:(NSComboBox *)aComboBox completedString:(NSString *)uncompletedString {
    uncompletedString =
        [[uncompletedString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if ([uncompletedString hasPrefix:@"SIG"]) {
        uncompletedString = [uncompletedString substringFromIndex:3];
    }

    if ([uncompletedString length] == 0) {
        return @"";
    }

    NSArray *signalNames = [[self class] signalNames];
    int x = [uncompletedString intValue];
    if (x > 0 && x < [signalNames count]) {
        return uncompletedString;
    }

    for (int i = 1; i < [signalNames count]; i++) {
        if ([signalNames[i] hasPrefix:uncompletedString]) {
            // Found a prefix match
            return signalNames[i];
        }
    }

    return nil;
}

@end

@interface iTermJobTreeViewController ()<iTermJobTreeOutlineViewDelegate, NSOutlineViewDataSource>
@end

@interface iTermJobProxy : NSObject
@property (nonatomic, strong) NSMutableArray<iTermJobProxy *> *children;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *fullName;
@property (nonatomic) pid_t pid;
@property (nonatomic) BOOL known;
@property (nonatomic, readonly) int depth;
@end

@implementation iTermJobProxy {
    NSString *_fullName;
}

- (instancetype)initWithProcessInfo:(iTermProcessInfo *)processInfo depth:(int)depth {
    self = [super init];
    if (self) {
        _depth = depth;
        _pid = processInfo.processID;
        _name = [(processInfo.argv0 ?: processInfo.name) copy];
        if (depth < 50) {
            _children = [[processInfo.sortedChildren mapWithBlock:^id(iTermProcessInfo *anObject) {
                return [[iTermJobProxy alloc] initWithProcessInfo:anObject depth:depth + 1];
            }] mutableCopy];
        }
    }
    return self;
}

- (void)moveFrom:(iTermJobProxy *)other {
    self.name = other.name;
    self.pid = other.pid;
    self.children = other.children;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p name=%@ pid=%@>", self.class, self, self.name, @(self.pid)];
}

- (NSString *)fullName {
    if (_fullName) {
        return _fullName;
    }
    _fullName = [iTermLSOF displayCommandForProcess:_pid execName:nil];
    if (!_fullName) {
        // login has this problem
        _fullName = _name;
    }
    return _fullName;
}
@end

@interface iTermJobTreeViewController()<NSMenuItemValidation>
@end

@implementation iTermJobTreeViewController {
    iTermJobProxy *_root;
    pid_t _pid;
    IBOutlet NSOutlineView *_outlineView;
    NSTimer *_timer;
    IBOutlet SignalPicker *signal_;  // TODO - use this
    IBOutlet NSButton *kill_;
    IBOutlet NSView *_vev;
    IBOutlet NSView *_signalContainer;
    iTermGraphicSource *_graphicSource;
    NSPopover *_infoPopover;
    NSButton *_inspectButton;
    NSButton *_popOutButton;
}

- (instancetype)initWithProcessID:(pid_t)pid
              processInfoProvider:(nullable id<ProcessInfoProvider>)processInfoProvider {
    self = [super initWithNibName:@"iTermJobTreeViewController" bundle:[NSBundle bundleForClass:[iTermJobTreeViewController class]]];
    if (self) {
        _pid = pid;
        _animateChanges = YES;
        _toolbarHeight = 38;
        _controlsBottomMargin = 8;
        _useVisualEffectView = YES;
        _graphicSource = [[iTermGraphicSource alloc] init];
        _graphicSource.disableTinting = YES;
        _processInfoProvider = processInfoProvider;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(jobTerminationMonitorStateDidChange:)
                                                     name:iTermJobTerminationMonitor.stateDidChangeNotificationName
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [_timer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)jobTerminationMonitorStateDidChange:(NSNotification *)notification {
    // Re-render visible job rows so the indicator appears or disappears. This also keeps
    // separate views (e.g. the toolbelt and a status bar popover) in sync, and removes
    // the bell as soon as a watched process exits.
    if (!_outlineView) {
        return;
    }
    const NSRange rows = [_outlineView rowsInRect:_outlineView.visibleRect];
    for (NSInteger row = rows.location; row < NSMaxRange(rows); row++) {
        id item = [_outlineView itemAtRow:row];
        if (item) {
            [_outlineView reloadItem:item];
        }
    }
}

- (void)awakeFromNib {
    kill_.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolPlay) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"JobTree.Clear", nil, [NSBundle mainBundle], @"Clear", @"Accessibility description for the kill/clear button")];
    _outlineView.style = NSTableViewStyleInset;
    _outlineView.backgroundColor = [NSColor clearColor];
    if (!_useVisualEffectView) {
        [_vev removeFromSuperview];
        _vev = nil;
    } else if (_useGlassEffectView) {
        if (@available(macOS 26, *)) {
            NSGlassEffectView *glassView = [[NSGlassEffectView alloc] initWithFrame:_vev.frame];
            glassView.autoresizingMask = _vev.autoresizingMask;
            NSView *superview = _vev.superview;
            [superview replaceSubview:_vev with:glassView];
            _vev = glassView;
        }
    }
    NSImage *magnifyingGlass = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolMagnifyingglass)
                                    accessibilityDescription:NSLocalizedStringWithDefaultValue(@"JobTree.Inspect", nil, [NSBundle mainBundle], @"Inspect", @"Accessibility description for the inspect (magnifying glass) button")];
    _inspectButton = [NSButton buttonWithImage:magnifyingGlass target:self action:@selector(inspect:)];
    _inspectButton.bordered = NO;
    _inspectButton.imageScaling = NSImageScaleProportionallyDown;
    _inspectButton.toolTip = NSLocalizedStringWithDefaultValue(@"JobTree.InspectTooltip", nil, [NSBundle mainBundle], @"Inspect the selected process", @"Tooltip for the inspect button");
    _inspectButton.refusesFirstResponder = YES;
    [self.view addSubview:_inspectButton];

    NSImage *popOutImage = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolMacwindowOnRectangle)
                                 accessibilityDescription:NSLocalizedStringWithDefaultValue(@"JobTree.OpenInWindow", nil, [NSBundle mainBundle], @"Open in Window", @"Accessibility description for the button that shows the job tree in a separate floating window")];
    _popOutButton = [NSButton buttonWithImage:popOutImage target:self action:@selector(popOutButtonPressed:)];
    _popOutButton.bordered = NO;
    _popOutButton.imageScaling = NSImageScaleProportionallyDown;
    _popOutButton.toolTip = NSLocalizedStringWithDefaultValue(@"JobTree.OpenInWindowTooltip", nil, [NSBundle mainBundle], @"Show jobs in a resizable floating window", @"Tooltip for the button that shows the job tree in a separate floating window");
    _popOutButton.refusesFirstResponder = YES;
    _popOutButton.hidden = YES;
    [self.view addSubview:_popOutButton];
    [self updateKillButtonEnabled];
}

- (void)setPopOut:(void (^)(iTermJobTreeViewController *))popOut {
    _popOut = [popOut copy];
    if (self.isViewLoaded) {
        self.view.needsLayout = YES;
    }
}

- (IBAction)popOutButtonPressed:(id)sender {
    if (_popOut) {
        _popOut(self);
    }
}

- (void)viewDidLayout {
    [super viewDidLayout];
    // The signal picker and send button are centered at the bottom with the
    // inspect button in the bottom-right corner and the pop-out button (if
    // any) in the bottom-left corner. When narrow, the signal controls slide
    // aside and then the picker shrinks to a minimum width. If that still
    // overlaps a corner button, hide the inspect button and then the pop-out
    // button.
    const CGFloat width = NSWidth(self.view.bounds);
    const CGFloat margin = 8;
    const CGFloat inspectSide = 22;
    const CGFloat inspectSpacing = 4;
    const CGFloat cornerButtonWidth = inspectSide + inspectSpacing;
    const CGFloat preferredPickerWidth = 129;
    const CGFloat minimumPickerWidth = 72;
    const CGFloat killSpacing = NSMinX(kill_.frame) - NSMaxX(signal_.frame);
    const CGFloat killWidth = NSWidth(kill_.frame);
    const CGFloat fixedWidth = killSpacing + killWidth;

    CGFloat leftLimit = margin + (_popOut ? cornerButtonWidth : 0);
    CGFloat rightLimit = width - margin - cornerButtonWidth;
    const BOOL showInspect = (rightLimit - leftLimit - fixedWidth >= minimumPickerWidth);
    if (!showInspect) {
        rightLimit = width - margin;
    }
    const BOOL showPopOut = (_popOut != nil &&
                             rightLimit - leftLimit - fixedWidth >= minimumPickerWidth);
    if (!showPopOut) {
        leftLimit = margin;
    }
    const CGFloat pickerWidth = MAX(minimumPickerWidth,
                                    MIN(preferredPickerWidth, rightLimit - leftLimit - fixedWidth));
    const CGFloat containerWidth = pickerWidth + fixedWidth;

    NSRect frame = _signalContainer.frame;
    frame.size.width = containerWidth;
    frame.origin.x = round((width - containerWidth) / 2.0);
    frame.origin.x = MAX(leftLimit, MIN(frame.origin.x, rightLimit - containerWidth));
    frame.origin.y = self.controlsBottomMargin;
    _signalContainer.frame = frame;

    NSRect pickerFrame = signal_.frame;
    pickerFrame.size.width = pickerWidth;
    signal_.frame = pickerFrame;
    NSRect killFrame = kill_.frame;
    killFrame.origin.x = NSMaxX(pickerFrame) + killSpacing;
    kill_.frame = killFrame;

    // Inspect button in the bottom-right corner, vertically centered on the
    // signal controls.
    _inspectButton.hidden = !showInspect;
    _inspectButton.frame = NSMakeRect(width - margin - inspectSide,
                                      round(NSMidY(frame) - inspectSide / 2.0),
                                      inspectSide, inspectSide);

    _popOutButton.hidden = !showPopOut;
    _popOutButton.frame = NSMakeRect(margin,
                                     round(NSMidY(frame) - inspectSide / 2.0),
                                     inspectSide, inspectSide);
}

- (void)viewDidAppear {
    [self updateKillButtonEnabled];

    if (!_timer) {
        __weak __typeof(self) weakSelf = self;
        _timer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer * _Nonnull timer) {
            [weakSelf periodicRefresh];
        }];
    }
    [self update];
}

- (void)viewDidDisappear {
    [_timer invalidate];
    _timer = nil;
    [_infoPopover close];
    _infoPopover = nil;
}

- (BOOL)anySelectedProcessHasChildren {
    __block BOOL result = NO;
    [_outlineView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL * _Nonnull stop) {
        iTermJobProxy *job = [self->_outlineView itemAtRow:idx];
        if (job.children.count > 0) {
            result = YES;
            *stop = YES;
        }
        return;
    }];
    return result;
}

- (BOOL)shouldQuit {
    // Build a complete localized sentence per case rather than injecting a translated noun phrase as
    // the object of "terminate", whose grammar (number, article, word order) differs by language.
    NSString *title;
    const NSUInteger count = _outlineView.selectedRowIndexes.count;
    if (count == 0) {
        return NO;
    }
    if ([self anySelectedProcessHasChildren]) {
        title = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"JobTree.ConfirmTerminateWithChildren", nil, [NSBundle mainBundle], @"Are you sure? This may terminate %ld processes and their children.", @"Confirmation before terminating processes and their child processes; %ld is the count"), (long)count];
    } else {
        title = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"JobTree.ConfirmTerminate", nil, [NSBundle mainBundle], @"Are you sure? This may terminate %ld processes.", @"Confirmation before terminating processes; %ld is the count"), (long)count];
    }

    const iTermWarningSelection selection =
    [iTermWarning showWarningWithTitle:title
                               actions:@[ iTermLocalizedOK(), iTermLocalizedCancel()]
                             accessory:nil
                            identifier:@"NoSyncSuppressSendSignal"
                           silenceable:kiTermWarningTypePermanentlySilenceable
                               heading:NSLocalizedStringWithDefaultValue(@"JobTree.ConfirmationNeeded", nil, [NSBundle mainBundle], @"Confirmation Needed", @"Heading for the terminate-processes confirmation dialog")
                                window:self.view.window];
    return selection == kiTermWarningSelection0;
}

- (IBAction)forceQuit:(id)sender {
    if (![self shouldQuit]) {
        return;
    }
    [_outlineView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL * _Nonnull stop) {
        iTermJobProxy *job = [self->_outlineView itemAtRow:idx];
        pid_t pid = job.pid;
        if (pid) {
            RLog(@"Send %d to %@", [signal_ intValue], @(pid));
            [self.processInfoProvider sendSignal:signal_.intValue
                                           toPID:pid];
            kill(pid, [signal_ intValue]);
#if DEBUG
            if (signal_.intValue == SIGINT) {
                [iTermKeyEventRecorder.instance recordIntr];
            }
#endif
        }
    }];
    [self update];
}

- (void)setProcessInfoProvider:(id<ProcessInfoProvider>)processInfoProvider {
    if (processInfoProvider == _processInfoProvider) {
        return;
    }
    _processInfoProvider = processInfoProvider;
    [self update];
}

- (void)periodicRefresh {
    if (self.willRefresh) {
        self.willRefresh(self);
    }
    [self update];
}

- (void)setPid:(pid_t)pid {
    if (pid == _pid) {
        return;
    }
    _pid = pid;
    [self update];
}

- (void)update {
    iTermProcessInfo *info = [self.processInfoProvider processInfoForPid:_pid];
    if (!info) {
        if (_root) {
            _root = nil;
            [_outlineView it_reloadDataWithoutLeaking];
        }
        return;
    }
    iTermJobProxy *newRoot = [[iTermJobProxy alloc] initWithProcessInfo:info depth:0];
    if (!_root || _root.pid != newRoot.pid) {
        // The pid changes on every tab switch in the toolbelt.
        _root = newRoot;
        DLog(@"reload");
        [_outlineView it_reloadDataWithoutLeaking];
        [_outlineView expandItem:nil expandChildren:YES];
        return;
    }
    [_outlineView beginUpdates];
    DLog(@"beginUpdates");
    [self updateOld:_root andNew:newRoot index:0 parent:nil];
    DLog(@"endUpdates");
    [_outlineView endUpdates];
}

- (void)updateOld:(iTermJobProxy *)old andNew:(iTermJobProxy *)new index:(NSUInteger)index parent:(iTermJobProxy *)parent {
    DLog(@"updateOld:%@ andNew:%@ index:%@ parent:%@", old, new, @(index), parent);
    if (old.pid != new.pid) {
        [old moveFrom:new];
        DLog(@"Reload %@ (recursive)", old);
        [_outlineView reloadItem:old reloadChildren:YES];
        return;
    }
    if (![old.name isEqualToString:new.name]) {
        old.name = new.name;
        DLog(@"Reload %@ (not recursive)", old);
        [_outlineView reloadItem:old reloadChildren:NO];
    }
    BOOL posthocReloadOld = NO;
    if ((old.children.count == 0) != (new.children.count == 0)) {
        posthocReloadOld = YES;
    }

    const NSUInteger oldCount = old.children.count;
    const NSUInteger newCount = new.children.count;
    NSArray<iTermJobProxy *> *oldChildren = [old.children copy];
    NSArray<iTermJobProxy *> *newChildren = [new.children copy];
    NSInteger o = 0, n = 0, i = 0, offset = 0;
    while (o < oldCount && n < newCount) {
        iTermJobProxy *oldChild = oldChildren[o];
        iTermJobProxy *newChild = newChildren[n];

        const pid_t oldPid = oldChildren[o].pid;
        const pid_t newPid = newChildren[n].pid;
        if (oldPid == newPid) {
            [self updateOld:oldChild andNew:newChild index:o parent:old];
            o++;
            n++;
        } else if (oldPid < newPid) {
            DLog(@"Remove index %@ of %@", @(o), old);
            [_outlineView removeItemsAtIndexes:[NSIndexSet indexSetWithIndex:o + offset] inParent:old withAnimation:self.animateChanges];
            offset -= 1;
            [old.children removeObject:oldChild];
            o++;
        } else {
            DLog(@"Insert index %@ in %@", @(i), old);
            [_outlineView insertItemsAtIndexes:[NSIndexSet indexSetWithIndex:o + offset] inParent:old withAnimation:self.animateChanges];
            [old.children insertObject:newChild atIndex:o + offset];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self->_outlineView expandItem:newChild expandChildren:YES];
            });
            offset += 1;
            n++;
        }
        i++;
    }
    while (o < oldCount) {
        DLog(@"Remove index %@ of %@", @(o), old);
        [_outlineView removeItemsAtIndexes:[NSIndexSet indexSetWithIndex:o + offset] inParent:old withAnimation:self.animateChanges];
        offset -= 1;
        [old.children removeObject:oldChildren[o]];
        o++;
    }
    while (n < newCount) {
        DLog(@"Insert index %@ in %@", @(i), old);
        [_outlineView insertItemsAtIndexes:[NSIndexSet indexSetWithIndex:o + offset] inParent:old withAnimation:self.animateChanges];
        [old.children insertObject:newChildren[n] atIndex:o + offset];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_outlineView expandItem:newChildren[n] expandChildren:YES];
        });
        offset += 1;
        n++;
    }
    if (posthocReloadOld) {
        DLog(@"Expandable changed for %@", old);
        [_outlineView reloadItem:old reloadChildren:NO];
        if (old.children.count) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self->_outlineView expandItem:old expandChildren:YES];
            });
        }
    }
}

- (void)updateKillButtonEnabled {
    const BOOL hasSelection = _outlineView.selectedRowIndexes.count > 0;
    signal_.enabled = hasSelection;
    kill_.enabled = (hasSelection && [signal_ isValid]);
    _inspectButton.enabled = hasSelection;
}

- (void)setFont:(NSFont *)font {
    [self view];
    _font = font;
    _outlineView.rowSizeStyle =  NSTableViewRowSizeStyleCustom;
    _outlineView.rowHeight = [NSTableView heightForTextCellUsingFont:font];
    [_outlineView it_reloadDataWithoutLeaking];
}

- (void)sizeOutlineViewToFit {
    NSRect frame = NSZeroRect;
    const NSSize fittingSize = [_outlineView fittingSize];
    const NSSize contentSize = [_outlineView.enclosingScrollView contentSize];
    frame.size = NSMakeSize(contentSize.width,
                            fittingSize.height);
    _outlineView.frame = frame;

    // Localization unneeded
    const CGFloat pidWidth = [[[[self tableCellViewWithString:@"MMMMMM" image:nil isJob:NO] textField] cell] cellSizeForBounds:_outlineView.bounds].width;
    _outlineView.tableColumns.lastObject.width = pidWidth;
    _outlineView.tableColumns.firstObject.width = MAX(_outlineView.tableColumns.firstObject.minWidth,
                                                      contentSize.width - pidWidth - _outlineView.intercellSpacing.width);

    // Setting column widths may cause the outline view to grow beyond contentSize
    // because NSOutlineView reserves space for the disclosure triangle area outside
    // of the column widths. Detect and compensate.
    const CGFloat overflow = _outlineView.frame.size.width - contentSize.width;
    if (overflow > 0) {
        _outlineView.tableColumns.firstObject.width = MAX(_outlineView.tableColumns.firstObject.minWidth,
                                                          _outlineView.tableColumns.firstObject.width - overflow);
        _outlineView.frame = frame;
    }

    const CGFloat toolbarHeight = self.toolbarHeight;
    _outlineView.enclosingScrollView.frame = NSMakeRect(0,
                                                        toolbarHeight,
                                                        self.view.frame.size.width,
                                                        MAX(0, self.view.frame.size.height - toolbarHeight));
}

#pragma mark - Actions

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(copyJobName:) ||
        menuItem.action == @selector(copyProcessID:)) {
        return [_outlineView clickedRow] >= 0;
    }
    if (menuItem.action == @selector(toggleNotifyOnTermination:)) {
        iTermJobProxy *info = [self clickedJob];
        const BOOL monitoring = (info.pid != 0 &&
                                 [[iTermJobTerminationMonitor sharedInstance] isMonitoringProcessID:info.pid]);
        menuItem.state = monitoring ? NSControlStateValueOn : NSControlStateValueOff;
        return info.pid != 0;
    }
    return [super validateMenuItem:menuItem];
}

- (iTermJobProxy *)clickedJob {
    const int row = [_outlineView clickedRow];
    if (row < 0) {
        return nil;
    }
    id item = [_outlineView itemAtRow:row];
    return item ?: _root;
}

- (IBAction)copyJobName:(id)sender {
    const int row = [_outlineView clickedRow];
    if (row < 0) {
        return;
    }
    id item = [_outlineView itemAtRow:row];
    iTermJobProxy *info = item ?: _root;
    if (!info.pid) {
        return;
    }
    // Use the escaped (shell-quotable) form so the user can paste directly into a shell.
    // Fall back to fullName (unescaped display form) if lsof fails.
    NSString *shellCommand = [iTermLSOF commandForProcess:info.pid execName:nil] ?: info.fullName;
    if (!shellCommand) {
        return;
    }
    NSPasteboard *pboard = [NSPasteboard generalPasteboard];
    [pboard declareTypes:@[ NSPasteboardTypeString ] owner:self];
    [pboard setString:shellCommand forType:NSPasteboardTypeString];
}

- (IBAction)copyProcessID:(id)sender {
    const int row = [_outlineView clickedRow];
    if (row < 0) {
        return;
    }
    id item = [_outlineView itemAtRow:row];
    iTermJobProxy *info = item ?: _root;
    if (!info.pid) {
        return;
    }
    NSPasteboard *pboard = [NSPasteboard generalPasteboard];
    [pboard declareTypes:@[ NSPasteboardTypeString ] owner:self];
    [pboard setString:[@(info.pid) stringValue] forType:NSPasteboardTypeString];
}

- (IBAction)toggleNotifyOnTermination:(id)sender {
    iTermJobProxy *info = [self clickedJob];
    if (!info.pid) {
        return;
    }
    iTermJobTerminationMonitor *monitor = [iTermJobTerminationMonitor sharedInstance];
    if ([monitor isMonitoringProcessID:info.pid]) {
        [monitor stopMonitoringProcessID:info.pid];
    } else {
        [monitor beginMonitoringProcessID:info.pid name:(info.name ?: info.fullName)];
    }
    // Changing the monitor posts a state-change notification, which reloads the affected
    // rows to show or hide the indicator (see jobTerminationMonitorStateDidChange:).
}

#pragma mark - Info popover

- (IBAction)inspect:(id)sender {
    [self jobTreeOutlineViewToggleInfoPopover:_outlineView];
}

- (void)jobTreeOutlineViewToggleInfoPopover:(NSOutlineView *)outlineView {
    if (_infoPopover.shown) {
        [_infoPopover close];
        _infoPopover = nil;
        return;
    }
    const NSInteger row = _outlineView.selectedRow;
    if (row < 0) {
        return;
    }
    iTermJobProxy *job = [_outlineView itemAtRow:row] ?: _root;
    if (!job.pid) {
        return;
    }
    // Prefer the unescaped display command; fall back to whatever we have.
    NSString *fullCommand = ([iTermLSOF displayCommandForProcess:job.pid execName:nil] ?:
                             job.fullName) ?: job.name;
    iTermJobInfoPopoverViewController *vc =
        [[iTermJobInfoPopoverViewController alloc] initWithPid:job.pid
                                                   fullCommand:fullCommand];
    NSPopover *popover = [[NSPopover alloc] init];
    popover.appearance = self.view.effectiveAppearance;
    popover.behavior = NSPopoverBehaviorTransient;
    popover.contentViewController = vc;
    const NSRect rect = [_outlineView rectOfRow:row];
    [popover showRelativeToRect:rect ofView:_outlineView preferredEdge:NSRectEdgeMaxX];
    _infoPopover = popover;
}

#pragma mark - NSOutlineViewDataSource

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(nullable id)item {
    if (item == nil) {
        NSInteger result = _root ? 1 : 0;
        DLog(@"Return that top level has %@ items", @(result));
        return result;
    }
    iTermJobProxy *info = item;
    DLog(@"Report that %@ has %@ children", info, @(info.children.count));
    return info.children.count;
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(nullable id)item {
    if (item == nil) {
        _root.known = YES;
        DLog(@"Return root %@", _root);
        return _root;
    }
    iTermJobProxy *info = item ?: _root;
    DLog(@"Return child %@ of %@: %@", @(index), info, info.children[index]);
    info.children[index].known = YES;
    return info.children[index];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    iTermJobProxy *info = item;
    return info.children.count > 0;
}

#pragma mark - NSOutlineViewDelegate

- (nullable NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(nullable NSTableColumn *)tableColumn item:(id)item {
    iTermJobProxy *info = item ?: _root;
    NSString *string;
    NSImage *image = nil;
    const BOOL isJob = [tableColumn.identifier isEqualToString:@"job"];
    const BOOL monitored = (isJob && info.pid &&
                            [[iTermJobTerminationMonitor sharedInstance] isMonitoringProcessID:info.pid]);
    if (isJob) {
        string = info.fullName ?: NSLocalizedStringWithDefaultValue(@"JobTree.Terminated", nil, [NSBundle mainBundle], @"(terminated)", @"Placeholder shown for a job that has terminated");
        NSImage *rawImage = [_graphicSource imageForJobName:info.name];
        if (rawImage) {
            image = [NSImage imageWithSize:rawImage.size flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
                NSColor *tint;
                if (self.view.effectiveAppearance.it_isDark) {
                    tint = [NSColor colorWithWhite:1 alpha:1];
                } else {
                    tint = [NSColor colorWithWhite:0 alpha:1];
                }
                NSImage *tinted = [rawImage it_imageWithTintColor:tint];
                [tinted drawInRect:dstRect
                          fromRect:NSZeroRect
                         operation:NSCompositingOperationSourceOver
                          fraction:0.5];
                return YES;
            }];
        }
    } else {
        string = [@(info.pid) stringValue];
    }
    if (string.length > 256) {
        string = [string substringToIndex:256];
    }
    string = [string stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    NSTableCellView *cell = [self tableCellViewWithString:string image:image isJob:isJob];
    if (monitored) {
        // Prefix the name with a monochrome SF Symbol bell so it is obvious the
        // job is being watched. An SF Symbol attachment (rather than an emoji
        // glyph) is guaranteed to render, and tagging it with
        // iTermDynamicProfileSymbolName lets the cell retint it to follow the
        // row's selection state and light/dark appearance.
        NSFont *font = self.font ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
        NSMutableAttributedString *attributed = [[self monitorIndicatorPrefixWithFont:font] mutableCopy];
        [attributed appendAttributedString:[[NSAttributedString alloc] initWithString:string
                                                                           attributes:@{ NSFontAttributeName: font }]];
        cell.textField.attributedStringValue = attributed;
        [(iTermJobTreeTextTableCellView *)cell it_updateDynamicSymbolTint];
    } else if (isJob) {
        // A reused job cell may still hold an attributed bell from when it was
        // monitored, so reset it to plain text.
        cell.textField.stringValue = string;
    }
    // Hovering any cell in the row reveals the full, untruncated command (the
    // visible text is clipped to the column width and capped at 256 chars).
    cell.toolTip = info.fullName ?: NSLocalizedStringWithDefaultValue(@"JobTree.Terminated", nil, [NSBundle mainBundle], @"(terminated)", @"Placeholder shown for a job that has terminated");
    return cell;
}

- (NSAttributedString *)monitorIndicatorPrefixWithFont:(NSFont *)font {
    NSImage *bell = [NSImage it_imageForSymbolName:@"bell"
                            accessibilityDescription:NSLocalizedStringWithDefaultValue(@"JobTree.BellAccessibility", nil, [NSBundle mainBundle], @"Will notify when this job terminates", @"Accessibility description for the bell indicator next to a monitored job")];
    if (!bell) {
        return [[NSAttributedString alloc] initWithString:@""];
    }
    NSImage *sized = [bell imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:font.pointSize
                                                                                                       weight:NSFontWeightRegular]] ?: bell;
    NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
    attachment.image = sized;
    NSMutableAttributedString *result =
        [[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];
    // The cell rerenders this attachment with a selection- and appearance-aware
    // color whenever its background style or effective appearance changes.
    [result addAttribute:iTermDynamicProfileSymbolName value:@"bell" range:NSMakeRange(0, result.length)];
    [result appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
    return result;
}

- (NSTableCellView *)tableCellViewWithString:(NSString *)string image:(NSImage *)image isJob:(BOOL)isJob {
    NSFont *font = self.font ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
    if (isJob && image != nil) {
        return [iTermJobTreeImageTableCellView viewWithString:string
                                                        image:image
                                                         font:font
                                                         from:_outlineView
                                                        owner:self];
    } else {
        return [iTermJobTreeTextTableCellView viewWithString:string
                                                        font:font
                                                        from:_outlineView
                                                       owner:self];
    }

}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    [self updateKillButtonEnabled];
}

- (id<NSPasteboardWriting>)outlineView:(NSOutlineView *)outlineView pasteboardWriterForItem:(id)item {
    iTermJobProxy *info = item ?: _root;
    NSPasteboardItem *pbItem = [[NSPasteboardItem alloc] init];
    NSString *aString = [@(info.pid) stringValue];
    [pbItem setString:aString forType:UTTypeUTF8PlainText.identifier];
    return pbItem;
}

#pragma mark - NSComboBoxDelegate

- (void)comboBoxSelectionIsChanging:(NSNotification *)notification {
    [self updateKillButtonEnabled];
}

@end

@implementation iTermJobTreeTextTableCellView {
    BOOL _emphasized;
}

+ (instancetype)viewWithString:(NSString *)string font:(NSFont *)font from:(NSTableView *)tableView owner:(id)owner {
    iTermJobTreeTextTableCellView *view = [tableView makeViewWithIdentifier:NSStringFromClass(self) owner:owner];
    if (!view) {
        view = [[self alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        view.autoresizesSubviews = YES;

        NSTextField *textField = [NSTextField newLabelStyledTextField];
        textField.font = font;
        view.textField = textField;
        [view addSubview:textField];
        textField.frame = view.bounds;
        textField.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        textField.cell.truncatesLastVisibleLine = YES;
    }
    view.textField.stringValue = string;
    [view layoutSubviews];
    return view;
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    [super setBackgroundStyle:backgroundStyle];
    _emphasized = (backgroundStyle == NSBackgroundStyleEmphasized);
    [self it_updateDynamicSymbolTint];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self it_updateDynamicSymbolTint];
}

- (void)it_updateDynamicSymbolTint {
    // Full strength and the bell's natural (font-derived) size, unlike the smaller,
    // dimmed profile symbols.
    [self.textField it_retintDynamicSymbolAttachmentsForEmphasized:_emphasized
                                                             alpha:1
                                                        symbolSize:NSZeroSize];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [self layoutSubviews];
}

- (void)layoutSubviews {
    [self layoutTextFieldWithLeftInset:0];
}

- (void)layoutTextFieldWithLeftInset:(CGFloat)leftInset {
    [self.textField sizeToFit];
    const CGFloat width = NSWidth(self.bounds);
    self.textField.frame = NSMakeRect(leftInset, -2, width - leftInset, NSHeight(self.textField.frame) + 4);
}

@end

@implementation iTermJobTreeImageTableCellView

+ (instancetype)viewWithString:(NSString *)string image:(NSImage *)image font:(NSFont *)font from:(NSTableView *)tableView owner:(id)owner {
    iTermJobTreeImageTableCellView *view = [tableView makeViewWithIdentifier:NSStringFromClass(self) owner:owner];
    if (!view) {
        view = [self viewWithString:string font:font from:tableView owner:owner];
    }
    // Reuse the existing image view on a recycled cell; creating a new one each time
    // would leave the prior image views stacked up as orphaned subviews.
    NSImageView *imageView = view.imageView;
    if (!imageView) {
        imageView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 2, 2)];
        imageView.alphaValue = 0.75;
        [view addSubview:imageView];
        view.imageView = imageView;
    }
    imageView.image = image;
    [view layoutSubviews];
    return view;
}

- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    [self layoutSubviews];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [self layoutSubviews];
}

- (void)layoutSubviews {
    const CGFloat height = [self.textField fittingSize].height;
    const CGFloat margin = 4;
    [self layoutTextFieldWithLeftInset:height + margin];

    self.imageView.frame = NSMakeRect(0, NSMaxY(self.textField.frame) - height, height, height);
}

- (BOOL)clipsToBounds {
    return YES;
}

- (BOOL)wantsDefaultClipping {
    return NO;
}
@end

