//
//  iTermProfileModelJournal.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/20/20.
//

#import <Foundation/Foundation.h>

#import "iTermProfile.h"

NS_ASSUME_NONNULL_BEGIN

@class NSMenu;
@class ProfileModel;
// Declared in Swift (iTermProfileModelJournal.swift).
@class iTermProfileModelJournalParams;

typedef enum {
    JOURNAL_ADD,
    JOURNAL_REMOVE,
    JOURNAL_REMOVE_ALL,
    JOURNAL_SET_DEFAULT
} JournalAction;

@protocol iTermProfileModelMenuController<NSObject>
- (void)addBookmark:(Profile *)b
             toMenu:(NSMenu *)menu
     startingAtItem:(int)skip
           withTags:(NSArray * _Nullable)tags
             params:(iTermProfileModelJournalParams *)params
              atPos:(int)theIndex
         identifier:(NSString * _Nullable)identifier;
@end

@protocol iTermProfileModelJournalModel<NSObject>
- (Profile *)profileWithGuid:(NSString *)guid;
- (id<iTermProfileModelMenuController>)menuController;
@end

NS_ASSUME_NONNULL_END
