//
//  CommandHistoryPopup.h
//  iTerm
//
//  Created by George Nachman on 1/14/14.
//
//

#import <Foundation/Foundation.h>
#import "iTermPopupWindowController.h"
#import "PopupEntry.h"

NS_ASSUME_NONNULL_BEGIN

@protocol VT100RemoteHostReading;

@interface CommandHistoryPopupEntry : PopupEntry
@property(nonatomic, copy, nullable) NSString *command;
@property(nonatomic, strong, nullable) NSDate *date;
@end

@interface CommandHistoryPopupWindowController : iTermPopupWindowController

@property (nonatomic) BOOL forwardKeyDown;

- (instancetype)initForAutoComplete:(BOOL)autocomplete;
- (null_unspecified instancetype)init NS_UNAVAILABLE;

// Returns uses if expand is NO or entries if it is YES.
- (nullable NSArray *)commandsForHost:(nullable id<VT100RemoteHostReading>)host
                       partialCommand:(nullable NSString *)partialCommand
                               expand:(BOOL)expand;


- (void)loadCommands:(nullable NSArray *)commands
      partialCommand:(nullable NSString *)partialCommand
 sortChronologically:(BOOL)sortChronologically;

@end

NS_ASSUME_NONNULL_END
