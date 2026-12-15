//
//  ArrangementsDataSource.h
//  iTerm
//
//  Created by George Nachman on 8/6/11.
//  Copyright 2011 Georgetech. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "ArrangementPreviewView.h"

@class iTermSavePanelItem;

@interface WindowArrangements : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, readonly, class) NSInteger generation;

+ (WindowArrangements *)sharedInstance;

// Loads the arrangements editor (the list of arrangements, a preview and buttons, in
// WindowArrangementsEditor.xib) into `container`, filling it. The classic Settings window's
// instance does this itself; the new window's page makes its own instance and calls this.
- (void)loadEditorIntoContainer:(NSView *)container;

+ (int)count;

+ (void)setArrangement:(NSArray *)arrangement withName:(NSString *)name;

+ (BOOL)hasWindowArrangement:(NSString *)name;

+ (NSArray *)arrangementWithName:(NSString *)name;

+ (NSString *)defaultArrangementName;
- (NSArray *)defaultArrangement;

+ (void)makeDefaultArrangement:(NSString *)name;

+ (NSArray *)allNames;

+ (void)refreshRestoreArrangementsMenu:(NSMenuItem *)menuItem
                          withSelector:(SEL)selector
                       defaultShortcut:(NSString *)defaultShortcut
                            identifier:(NSString *)identifier;

+ (void)nameForNewArrangement:(void (^)(NSString *))completion;
// remembersSpaces is whether the user wants the windows to reopen on the
// desktops they are on now.
+ (void)selectNameAndWhetherToIncludeContentsWithCompletion:(void (^)(NSString *name, iTermSavePanelItem *saveItem, BOOL remembersSpaces))completion;

- (IBAction)setDefault:(id)sender;
- (IBAction)deleteSelectedArrangement:(id)sender;

@end
