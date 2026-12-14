//
//  DownloadManager.h
//  iTerm
//
//  Created by George Nachman on 12/21/13.
//
//

#import <Cocoa/Cocoa.h>
#import "TransferrableFile.h"

@class TransferrableFileMenuItemViewController;
@class iTermMenuTrackingWatchdog;

@interface FileTransferManager : NSObject

@property(nonatomic, readonly) NSMutableArray *files;

+ (instancetype)sharedInstance;
- (void)removeItem:(TransferrableFileMenuItemViewController *)viewController;
- (void)animateImage:(NSImage *)image intoDownloadsMenuFromPoint:(NSPoint)point onScreen:(NSScreen *)screen;
// These act on a later turn of the run loop, never on the caller's stack.
- (void)openDownloadsMenu;
- (void)openUploadsMenu;
// Refresh the menu bar once per launch after adding a transfer menu on macOS 27.
- (void)refreshMenuBarIfNeeded;

#pragma mark - Calls made by subclasses of TransferrableFile

// Connection initiation has started.
- (void)transferrableFileDidStartTransfer:(TransferrableFile *)transferrableFile;

// Stop was requested.
- (void)transferrableFileWillStop:(TransferrableFile *)transferrableFile;

// A transfer stopped with -stop has finally stopped.
- (void)transferrableFileDidStopTransfer:(TransferrableFile *)transferrableFile;

// Number of bytes transferred has changed or total size has been discovered.
- (void)transferrableFileProgressDidChange:(TransferrableFile *)transferrableFile;

// |error| is nil on success
- (void)transferrableFile:(TransferrableFile *)transferrableFile
    didFinishTransmissionWithError:(NSError *)error;

// Shows a modal alert with the text in |prompt| and a freeform keyboard input. Returns the
// value entered.
- (void)transferrableFile:(TransferrableFile *)transferrableFile
        interactivePrompt:(NSString *)prompt
               completion:(void (^)(NSString *password))completion;

// Shows message, returns YES if OK, NO if Cancel
- (BOOL)transferrableFile:(TransferrableFile *)transferrableFile
                    title:(NSString *)title
           confirmMessage:(NSString *)message;

- (void)removeAllDownloads;
- (void)removeAllUploads;

@end

// Exposed for tests.
@interface FileTransferManager (Testing)
- (void)setPasswordManagerCompletionForTesting:(void (^)(NSString *password))completion;
- (void)iTermPasswordManagerEnterPassword:(NSString *)password broadcast:(BOOL)broadcast;
- (void)iTermPasswordManagerDidClose;
+ (void)setOpensMenusForTesting:(BOOL)opensMenus;
// Whether the Downloads or Uploads menu lists the transfer.
- (BOOL)isListingTransferrableFileForTesting:(TransferrableFile *)transferrableFile;
// The watchdog of the last menu iTerm2 pressed.
@property(nonatomic, retain) iTermMenuTrackingWatchdog *menuTrackingWatchdogForTesting;
// Presses a menu now, ignoring setOpensMenusForTesting:. Pass an identifier no menu has: pressing a
// real menu while the test host is active runs its tracking loop and stops the test runner.
- (BOOL)pressMenuForTesting:(NSMenu *)menu accessibilityIdentifier:(NSString *)identifier;
@end
