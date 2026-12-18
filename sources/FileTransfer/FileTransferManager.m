//
//  DownloadManager.m
//  iTerm
//
//  Created by George Nachman on 12/21/13.
//
//

#import "FileTransferManager.h"
#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermWarning.h"
#import "iTermApplicationDelegate.h"
#import "iTermPasswordManagerWindowController.h"
#import "NSArray+iTerm.h"
#import "TransferrableFileMenuItemViewController.h"

// Finished downloads will be automatically removed from the downloads menu after this number of
// seconds.
static const NSTimeInterval kMaximumTimeToKeepFinishedDownload = 24 * 60 * 60;

@interface FileTransferManager ()<iTermPasswordManagerDelegate>
@property(nonatomic, retain) NSMutableArray *files;
- (BOOL)brieflyOpenMenu:(NSMenu *)menu accessibilityIdentifier:(NSString *)identifier;
@end

@implementation FileTransferManager {
    NSMutableArray *_viewControllers;
    NSTimer *_timer;  // cleanUpMenus timer. weak reference.
    // The Uploads menu is inserted once per launch and never removed, so once it has been opened
    // its title has been drawn.
    BOOL _hasRefreshedMenuBar;
    // Ends the tracking session of a menu we pressed if it gets stuck.
    iTermMenuTrackingWatchdog *_menuTrackingWatchdog;
    iTermPasswordManagerWindowController *_passwordManagerWindowController;
    void (^_passwordCompletion)(NSString *password);
}

+ (instancetype)sharedInstance {
    static id instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _files = [[NSMutableArray alloc] init];
        _viewControllers = [[NSMutableArray alloc] init];
        _timer = [NSTimer scheduledTimerWithTimeInterval:60 * 10
                                                  target:self
                                                selector:@selector(cleanUpMenus)
                                                userInfo:nil
                                                 repeats:YES];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_files release];
    [_viewControllers release];
    [_passwordCompletion release];
    [_menuTrackingWatchdog release];
    [super dealloc];
}

- (void)cleanUpMenus {
    NSMutableArray *controllersToRemove = [NSMutableArray array];
    for (TransferrableFileMenuItemViewController *controller in _viewControllers) {
        if ([controller timeSinceLastStatusChange] > kMaximumTimeToKeepFinishedDownload &&
            controller.transferrableFile.status != kTransferrableFileStatusStarting &&
            controller.transferrableFile.status != kTransferrableFileStatusTransferring &&
            controller.transferrableFile.status != kTransferrableFileStatusCancelling) {
            [controller.view.enclosingMenuItem.menu removeItem:controller.view.enclosingMenuItem];
            [controllersToRemove addObject:controller];
        }
    }

    for (TransferrableFileMenuItemViewController *controller in controllersToRemove) {
        [_viewControllers removeObject:controller];
    }
}

- (NSMenu *)downloadsMenu {
    iTermApplicationDelegate *ad = [iTermApplication.sharedApplication delegate];
    return [ad downloadsMenu];
}

- (NSMenu *)uploadsMenu {
    iTermApplicationDelegate *ad = [iTermApplication.sharedApplication delegate];
    return [ad uploadsMenu];
}

- (void)animateImage:(NSImage *)image
            intoMenu:(AXUIElementRef)menuElement
           fromPoint:(NSPoint)point
            onScreen:(NSScreen *)screen {
    if (!menuElement) {
        return;
    }
    CFTypeRef temp = NULL;
    AXUIElementCopyAttributeValue(menuElement, kAXPositionAttribute, (CFTypeRef *)&temp);
    if (!temp) {
        return;
    }

    CGPoint position;
    AXValueGetValue(temp, kAXValueCGPointType, &position);
    CFRelease(temp);
    CFRelease(menuElement);

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(point.x,
                                                                        point.y,
                                                                        image.size.width,
                                                                        image.size.height)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSImageView  *imageView =
        [[[NSImageView alloc] initWithFrame:NSMakeRect(0,
                                                       0,
                                                       image.size.width,
                                                       image.size.height)] autorelease];
    imageView.image = image;
    window.contentView = imageView;
    [window makeKeyAndOrderFront:nil];
    [window setLevel:NSMainMenuWindowLevel];

    // Todo: deal with multiple screens, mavericks
    const CGFloat menuBarHeight =
        [[[NSApplication sharedApplication] mainMenu] menuBarHeight];
    position.y = screen.frame.size.height - position.y - menuBarHeight;

    [window.animator setFrame:NSMakeRect(position.x,
                                         position.y,
                                         window.frame.size.width,
                                         window.frame.size.height)
                      display:YES];
    [self performSelector:@selector(fadeWindowOut:)
               withObject:window
               afterDelay:[[NSAnimationContext currentContext] duration]];
}

- (void)animateImage:(NSImage *)image intoDownloadsMenuFromPoint:(NSPoint)point onScreen:(NSScreen *)screen {
    AXUIElementRef menuElement = [self downloadsMenuElement];
    [self animateImage:image intoMenu:menuElement fromPoint:point onScreen:screen];
}

- (void)fadeWindowOut:(NSWindow *)window {
    // Fade the animation window out, then take it off screen and release it. Simply releasing the
    // window is not enough: an on-screen NSWindow is retained by AppKit's window list, so -release
    // only balances the +1 from -alloc and the (now invisible, alpha-0) window would linger in
    // -[NSApp orderedWindows] forever. That stray ordered window makes AppKit believe iTerm2 still
    // has a visible window after the last terminal closes, so a Dock-icon reopen never triggers
    // -applicationOpenUntitledFile: and no new terminal window opens (issue 12996). -orderOut: is
    // what actually removes it from the ordered-window list.
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        window.animator.alphaValue = 0;
    } completionHandler:^{
        [window orderOut:nil];
        [window release];
    }];
}

- (AXUIElementRef)downloadsMenuElement {
    return [self menuElementWithAXIdentifier:iTermDownloadsMenuAXIdentifier];
}

// Find a top-level menu bar element by its accessibility identifier. We match on the
// identifier rather than the title because titles are localizable but identifiers are not,
// so this keeps working when the menu bar is translated.
- (AXUIElementRef)menuElementWithAXIdentifier:(NSString *)identifier {
    AXUIElementRef appElement = AXUIElementCreateApplication(getpid());
    AXUIElementRef menuBar;
    AXError error = AXUIElementCopyAttributeValue(appElement,
                                                  kAXMenuBarAttribute,
                                                  (CFTypeRef *)&menuBar);
    CFRelease(appElement);
    if (error) {
        return NULL;
    }

	CFIndex count = -1;
	error = AXUIElementGetAttributeValueCount(menuBar, kAXChildrenAttribute, &count);
    if (error) {
        CFRelease(menuBar);
        return NULL;
    }

	NSArray *children = nil;
    // Despite what the name would suggest, the children array and its contents don't seen to need
    // too be released by us.
	error = AXUIElementCopyAttributeValues(menuBar,
                                           kAXChildrenAttribute,
                                           0,
                                           count,
                                           (CFArrayRef *)&children);
    if (error) {
        CFRelease(menuBar);
        return NULL;
    }

    for (id child in children) {
        AXUIElementRef element = (AXUIElementRef)child;
        id elementIdentifier;
        error = AXUIElementCopyAttributeValue(element,
                                              kAXIdentifierAttribute,
                                              (CFTypeRef *)&elementIdentifier);
        if (error) {
            continue;
        }
        BOOL found = [elementIdentifier isEqualToString:identifier];
        CFRelease(elementIdentifier);
        if (found) {
            return element;
        }
    }

    DLog(@"No menu bar element found with accessibility identifier %@", identifier);
    return NULL;
}

// Tests turn this off: pressing the menu tracks it modally and stops the test runner.
static BOOL gFileTransferManagerOpensMenus = YES;

+ (void)setOpensMenusForTesting:(BOOL)opensMenus {
    gFileTransferManagerOpensMenus = opensMenus;
}

- (void)openDownloadsMenu {
    [self performMenuActionOnRunLoop:@selector(pressDownloadsMenu) inModes:@[ NSRunLoopCommonModes ]];
}

- (void)openUploadsMenu {
    [self performMenuActionOnRunLoop:@selector(pressUploadsMenu) inModes:@[ NSRunLoopCommonModes ]];
}

// The refresh is cosmetic and should go unnoticed, so it waits for the default mode rather than
// taking over a menu the user is browsing or interrupting a drag or modal.
- (void)refreshMenuBarIfNeeded {
    [self performMenuActionOnRunLoop:@selector(refreshMenuBarNow) inModes:@[ NSDefaultRunLoopMode ]];
}

// Pressing a menu runs its nested tracking loop. Do it from a run-loop timer, not the caller's
// stack: callers are often main-queue blocks, and libdispatch doesn't drain the main queue
// reentrantly, so nothing else dispatched to the main queue would run until the menu closed.
- (void)performMenuActionOnRunLoop:(SEL)selector inModes:(NSArray<NSRunLoopMode> *)modes {
    if (!gFileTransferManagerOpensMenus) {
        return;
    }
    [self performSelector:selector withObject:nil afterDelay:0 inModes:modes];
}

- (void)pressDownloadsMenu {
    [self pressMenu:[self downloadsMenu] accessibilityIdentifier:iTermDownloadsMenuAXIdentifier];
}

- (void)pressUploadsMenu {
    if ([self pressMenu:[self uploadsMenu] accessibilityIdentifier:iTermUploadsMenuAXIdentifier]) {
        // Opening the menu draws its title, so it needs no refresh.
        _hasRefreshedMenuBar = YES;
    }
}

// Opens a menu-bar menu and watches its tracking session, ending it if it gets stuck. The press
// returns before AppKit opens the menu from a run-loop block, but the watchdog starts first so
// it is watching however the press behaves.
- (BOOL)pressMenu:(NSMenu *)menu accessibilityIdentifier:(NSString *)identifier {
    // A press that is still opening or open has its own watchdog. Pressing again would replace
    // it, leaving that session unwatched, and the menu bar would get a second press. Poll it first
    // so a menu that closed since its last poll doesn't hold up this press.
    [_menuTrackingWatchdog tick];
    if (_menuTrackingWatchdog && !_menuTrackingWatchdog.isFinished) {
        DLog(@"Not pressing menu %@ because a menu iTerm2 pressed is still being watched", identifier);
        return NO;
    }
    iTermMenuTrackingWatchdog *watchdog = [[[iTermMenuTrackingWatchdog alloc] initWithMenu:menu] autorelease];
    [watchdog start];
    if (![self pressMenuBarItemWithAXIdentifier:identifier]) {
        return NO;
    }
    [_menuTrackingWatchdog autorelease];
    _menuTrackingWatchdog = [watchdog retain];
    return YES;
}

- (void)refreshMenuBarNow {
    if (_hasRefreshedMenuBar) {
        return;
    }
    _hasRefreshedMenuBar = YES;
    if (![self brieflyOpenMenu:[self uploadsMenu] accessibilityIdentifier:iTermUploadsMenuAXIdentifier]) {
        _hasRefreshedMenuBar = NO;
    }
}

// On macOS 27, inserting a top-level menu can update the menu model and bar layout
// while leaving its title blank until the next menu interaction. Briefly opening
// and closing a menu forces AppKit to redraw the bar. Unlike replacing NSApp.mainMenu,
// this preserves the installed menu objects and avoids the related shortcut-tracking bug.
// See https://github.com/AvaloniaUI/Avalonia/issues/22285.
// Call only after pending pastes drain: menu tracking pauses their default-mode timers.
- (BOOL)brieflyOpenMenu:(NSMenu *)menu accessibilityIdentifier:(NSString *)identifier {
    NSTimer *closeTimer = [NSTimer timerWithTimeInterval:0.01 repeats:NO block:^(NSTimer *timer) {
        DLog(@"Closing briefly opened menu %@", identifier);
        [menu cancelTrackingWithoutAnimation];
    }];
    // Menu tracking pauses default-mode timers. Also register in default mode in case
    // pressing the menu fails, so the one-shot timer is still retired.
    NSRunLoop *runLoop = [NSRunLoop mainRunLoop];
    [runLoop addTimer:closeTimer forMode:NSEventTrackingRunLoopMode];
    [runLoop addTimer:closeTimer forMode:NSDefaultRunLoopMode];
    DLog(@"Briefly opening menu %@ for 10 ms", identifier);
    const BOOL pressed = [self pressMenuBarItemWithAXIdentifier:identifier];
    if (!pressed) {
        [closeTimer invalidate];
    }
    return pressed;
}

// Pressing a menu while another app is active starts a menu tracking session the user can't
// reach, and it may never end, which leaves iTerm2 ignoring all input (issue 13290). Pressing
// one while the user is in another menu would take that menu away from them. So the press
// happens only when iTerm2 is active and no menu-bar menu is open.
- (BOOL)pressMenuBarItemWithAXIdentifier:(NSString *)identifier {
    if (![NSApp isActive]) {
        DLog(@"Not pressing menu %@ because iTerm2 is not the active app", identifier);
        return NO;
    }
    if ([[NSApp mainMenu] highlightedItem]) {
        DLog(@"Not pressing menu %@ because a menu-bar menu is open", identifier);
        return NO;
    }
    AXUIElementRef menuElement = [self menuElementWithAXIdentifier:identifier];
    if (!menuElement) {
        DLog(@"Can't press menu %@: no menu-bar element", identifier);
        return NO;
    }
    const AXError error = AXUIElementPerformAction(menuElement, kAXPressAction);
    CFRelease(menuElement);
    DLog(@"Press of menu %@ returned %d", identifier, (int)error);
    return error == kAXErrorSuccess;
}

- (void)removeAllDownloads {
    NSArray *removableStatuses = @[ @(kTransferrableFileStatusFinishedSuccessfully),
                                    @(kTransferrableFileStatusFinishedWithError),
                                    @(kTransferrableFileStatusCancelled) ];

    NSArray *downloads = [_viewControllers filteredArrayUsingBlock:^BOOL(TransferrableFileMenuItemViewController *anObject) {
        return anObject.transferrableFile.isDownloading && [removableStatuses containsObject:@(anObject.transferrableFile.status)];
    }];
    for (TransferrableFileMenuItemViewController *controller in downloads) {
        [self removeItem:controller];
    }
}

- (void)removeAllUploads {
    NSArray *removableStatuses = @[ @(kTransferrableFileStatusFinishedSuccessfully),
                                    @(kTransferrableFileStatusFinishedWithError),
                                    @(kTransferrableFileStatusCancelled) ];
    NSArray *downloads = [_viewControllers filteredArrayUsingBlock:^BOOL(TransferrableFileMenuItemViewController *anObject) {
        return !anObject.transferrableFile.isDownloading && [removableStatuses containsObject:@(anObject.transferrableFile.status)];
    }];
    for (TransferrableFileMenuItemViewController *controller in downloads) {
        [self removeItem:controller];
    }
}

- (TransferrableFileMenuItemViewController *)viewControllerForTransferrableFile:(TransferrableFile *)transferrableFile {
    for (TransferrableFileMenuItemViewController *controller in _viewControllers) {
        if (controller.transferrableFile == transferrableFile) {
            return controller;
        }
    }
    return nil;
}

- (BOOL)pressMenuForTesting:(NSMenu *)menu accessibilityIdentifier:(NSString *)identifier {
    return [self pressMenu:menu accessibilityIdentifier:identifier];
}

- (iTermMenuTrackingWatchdog *)menuTrackingWatchdogForTesting {
    return _menuTrackingWatchdog;
}

- (void)setMenuTrackingWatchdogForTesting:(iTermMenuTrackingWatchdog *)watchdog {
    [_menuTrackingWatchdog autorelease];
    _menuTrackingWatchdog = [watchdog retain];
}

- (BOOL)isListingTransferrableFileForTesting:(TransferrableFile *)transferrableFile {
    return [self viewControllerForTransferrableFile:transferrableFile] != nil;
}

- (NSMenuItem *)menuItemForTransferrableFile:(TransferrableFile *)transferrableFile {
    NSMenuItem *item = [[NSMenuItem alloc] init];
    TransferrableFileMenuItemViewController *controller =
        [[[TransferrableFileMenuItemViewController alloc] initWithTransferrableFile:transferrableFile] autorelease];
    [_viewControllers addObject:controller];
    item.view = [controller view];
    [item setEnabled:YES];
    [item setTarget:controller];
    [item setAction:@selector(itemSelected:)];

    NSMenu *submenu = [[[NSMenu alloc] init] autorelease];
    NSMenuItem *subItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"FileTransfer.Stop", nil, [NSBundle mainBundle], @"Stop", @"Menu item to stop an in-progress transfer")
                                                      action:@selector(stop:)
                                               keyEquivalent:@""] autorelease];
    [subItem setTarget:controller];
    [submenu addItem:subItem];
    controller.stopSubItem = subItem;

    if (transferrableFile.isDownloading) {
        subItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"FileTransfer.ShowInFinder", nil, [NSBundle mainBundle], @"Show in Finder", @"Menu item to reveal a downloaded file in Finder")
                                              action:@selector(showInFinder:)
                                       keyEquivalent:@""] autorelease];
        [subItem setTarget:controller];
        [submenu addItem:subItem];
        controller.showInFinderSubItem = subItem;
    }

    subItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"FileTransfer.RemoveFromList", nil, [NSBundle mainBundle], @"Remove from List", @"Menu item to remove a transfer from the transfers list")
                                          action:@selector(removeFromList:)
                                   keyEquivalent:@""] autorelease];
    [subItem setTarget:controller];
    [submenu addItem:subItem];
    controller.removeFromListSubItem = subItem;

    if (transferrableFile.isDownloading) {
        subItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"General.Open", nil, [NSBundle mainBundle], @"Open", @"Open: used on buttons, menu items and window titles")
                                              action:@selector(open:)
                                       keyEquivalent:@""] autorelease];
        [subItem setTarget:controller];
        [submenu addItem:subItem];
        controller.openSubItem = subItem;
    }

    subItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"FileTransfer.GetInfo", nil, [NSBundle mainBundle], @"Get Info", @"Menu item to show information about a transferred file")
                                          action:@selector(getInfo:)
                                   keyEquivalent:@""] autorelease];
    [subItem setTarget:controller];
    [submenu addItem:subItem];
    controller.openSubItem = subItem;

    item.submenu = submenu;

    [controller update];
    return item;
}

- (NSMenu *)menuForFile:(TransferrableFile *)transferrableFile {
    if (transferrableFile.isDownloading) {
        return [self downloadsMenu];
    } else {
        return [self uploadsMenu];
    }
}

- (void)transferrableFileDidStartTransfer:(TransferrableFile *)transferrableFile {
    RLog(@"Transfer started");
    [[self menuForFile:transferrableFile] addItem:[self menuItemForTransferrableFile:transferrableFile]];
    TransferrableFileMenuItemViewController *controller = [self viewControllerForTransferrableFile:transferrableFile];
    [controller update];
}

// Number of bytes transferred has changed or total size has been discovered.
- (void)transferrableFileProgressDidChange:(TransferrableFile *)transferrableFile {
    TransferrableFileMenuItemViewController *controller = [self viewControllerForTransferrableFile:transferrableFile];
    [controller update];
}

// |error| is nil on success
- (void)transferrableFile:(TransferrableFile *)transferrableFile
    didFinishTransmissionWithError:(NSError *)error {
    if (error && (transferrableFile.status == kTransferrableFileStatusCancelling ||
                  transferrableFile.status == kTransferrableFileStatusCancelled)) {
        // It was stopped (usually by the user), so the error is how stopping ended it, not a
        // failure.
        RLog(@"Transfer stopped by the user ended with error %@", error);
        [self transferrableFileDidStopTransfer:transferrableFile];
        return;
    }
    if (error) {
        [transferrableFile didFailWithError:error.localizedDescription ?: NSLocalizedStringWithDefaultValue(@"FileTransfer.UnknownError", nil, [NSBundle mainBundle], @"File transfer failed with an unknown error", @"Error shown when a file transfer fails without a specific reason")];
    } else {
        transferrableFile.status = kTransferrableFileStatusFinishedSuccessfully;
    }
    RLog(@"Transfer finished. error=%@", error);

    TransferrableFileMenuItemViewController *controller = [self viewControllerForTransferrableFile:transferrableFile];
    [controller update];

    // Call the completion block if set
    if (transferrableFile.completionBlock) {
        BOOL success = (error == nil);
        NSString *errorMessage = error.localizedDescription;
        transferrableFile.completionBlock(success, errorMessage);
        transferrableFile.completionBlock = nil;  // Clear to avoid retain cycles
    }
}

- (void)transferrableFileWillStop:(TransferrableFile *)transferrableFile {
    RLog(@"file transfer stop requested");
    transferrableFile.status = kTransferrableFileStatusCancelling;
    TransferrableFileMenuItemViewController *controller = [self viewControllerForTransferrableFile:transferrableFile];
    [controller update];
}

- (void)transferrableFileDidStopTransfer:(TransferrableFile *)transferrableFile {
    RLog(@"file transfer stopped");
    transferrableFile.status = kTransferrableFileStatusCancelled;
    TransferrableFileMenuItemViewController *controller = [self viewControllerForTransferrableFile:transferrableFile];
    [controller update];

    // Call the completion block if set (transfer was cancelled)
    if (transferrableFile.completionBlock) {
        transferrableFile.completionBlock(NO, NSLocalizedStringWithDefaultValue(@"FileTransfer.TransferCancelled", nil, [NSBundle mainBundle], @"Transfer cancelled", @"Message reported when a file transfer was cancelled"));
        transferrableFile.completionBlock = nil;
    }
}


// Shows a modal alert with the text in |prompt| and a freeform keyboard input. Returns the
// value entered.
- (void)transferrableFile:(TransferrableFile *)transferrableFile
        interactivePrompt:(NSString *)prompt
               completion:(void (^)(NSString *password))completion {
    NSString *text = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"FileTransfer.AuthenticateTitle", nil, [NSBundle mainBundle], @"Authenticate %@", @"Title of the authentication dialog; %@ is who is requesting authentication"), transferrableFile.authRequestor];
    // An iTermWarning so the companion app can show the prompt and answer it. This comes up some
    // time after a transfer starts, possibly with nobody at the Mac.
    iTermWarning *warning = [[[iTermWarning alloc] init] autorelease];
    warning.heading = text;
    warning.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"FileTransfer.AuthPrompt", nil, [NSBundle mainBundle], @"Please enter the %1$@ for %2$@ to begin %3$@.", @"Prompt asking for a credential; first %@ is the credential type (e.g. password), second %@ is who is requesting it, third %@ is the operation name"),
                             prompt, transferrableFile.authRequestor,
                             transferrableFile.protocolName];
    warning.actionLabels = @[ iTermLocalizedOK(),
                              iTermLocalizedCancel(),
                              NSLocalizedStringWithDefaultValue(@"FileTransfer.PasswordManager", nil, [NSBundle mainBundle], @"Password Manager…", @"Button to open the password manager to fill in credentials") ];
    warning.cancelLabel = iTermLocalizedCancel();
    warning.warningType = kiTermWarningTypePersistent;
    // The password manager opens on this Mac, where the companion app cannot see or operate it.
    warning.warningActions.lastObject.notOfferedRemotely = YES;

    NSSecureTextField *input =
        [[[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 24)] autorelease];
    [input setStringValue:@""];
    warning.accessory = input;
    warning.initialFirstResponder = input;
    // Localization unneeded
    warning.remoteInputs = @[ [iTermWarningRemoteInput secretInputWithIdentifier:@"password"
                                                                           label:nil
                                                                       textField:input] ];
    const iTermWarningSelection selection = [warning runModal];
    if (selection == kiTermWarningSelection0) {
        [input validateEditing];
        completion([input stringValue]);
    } else if (selection == kiTermWarningSelection2) {
        [self asynchronouslySelectPasswordFromPasswordManager:completion];
    } else {
        completion(nil);
    }
}

- (void)asynchronouslySelectPasswordFromPasswordManager:(void (^)(NSString *password))completion {
    if (_passwordManagerWindowController) {
        completion(nil);
        return;
    }
    _passwordManagerWindowController = [[iTermPasswordManagerWindowController alloc] init];
    _passwordManagerWindowController.delegate = self;
    [[_passwordManagerWindowController window] makeKeyAndOrderFront:nil];
    _passwordCompletion = [completion copy];
}

// Shows message, returns YES if OK, NO if Cancel
- (BOOL)transferrableFile:(TransferrableFile *)transferrableFile
                    title:(NSString *)title
           confirmMessage:(NSString *)message {
    const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:message
                                   actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                             actionMapping:nil
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:title
                               cancelLabel:iTermLocalizedCancel()
                                    window:nil];
    return (selection == kiTermWarningSelection0);
}

- (void)removeItem:(TransferrableFileMenuItemViewController *)viewController {
    NSMenuItem *item = [viewController.view enclosingMenuItem];
    [[item menu] removeItem:item];
    [_viewControllers removeObject:viewController];
}

// Calls the pending password completion, if any, at most once. The ivar is cleared before the
// call so a reentrant delegate callback cannot run it a second time.
- (void)finishPasswordManagerSelectionWithPassword:(NSString *)password {
    void (^completion)(NSString *) = _passwordCompletion;
    if (!completion) {
        return;
    }
    _passwordCompletion = nil;
    completion(password);
    [completion release];
}

- (void)setPasswordManagerCompletionForTesting:(void (^)(NSString *password))completion {
    [_passwordCompletion release];
    _passwordCompletion = [completion copy];
}

#pragma mark - iTermPasswordManagerDelegate

- (BOOL)iTermPasswordManagerCanEnterPassword {
    return YES;
}

- (void)iTermPasswordManagerEnterPassword:(NSString *)password broadcast:(BOOL)broadcast {
    DLog(@"Password manager entered a password");
    [self finishPasswordManagerSelectionWithPassword:password];
    _passwordManagerWindowController.delegate = nil;
    _passwordManagerWindowController = nil;
}

- (void)iTermPasswordManagerEnterUserName:(NSString *)username broadcast:(BOOL)broadcast {
    assert(false);
}

- (BOOL)iTermPasswordManagerCanEnterUserName {
    return NO;
}

- (BOOL)iTermPasswordManagerCanBroadcast {
    return NO;
}

- (void)iTermPasswordManagerDidClose {
    // Closing without choosing a password cancels the request. The transfer waits on this
    // completion, so it must be called exactly once (nil means cancel).
    DLog(@"Password manager closed");
    [self finishPasswordManagerSelectionWithPassword:nil];
    _passwordManagerWindowController.delegate = nil;
    _passwordManagerWindowController = nil;
}

@end
