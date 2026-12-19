//
//  TmuxStateParser.h
//  iTerm
//
//  Created by George Nachman on 11/30/11.
//  Copyright (c) 2011 Georgetech. All rights reserved.
//

#import <Foundation/Foundation.h>

extern NSString *kStateDictSavedGrid;
extern NSString *kStateDictAltSavedCX;
extern NSString *kStateDictAltSavedCY;
extern NSString *kStateDictCursorX;
extern NSString *kStateDictCursorY;
extern NSString *kStateDictPaneWidth;
extern NSString *kStateDictPaneHeight;
extern NSString *kStateDictScrollRegionUpper;
extern NSString *kStateDictScrollRegionLower;
extern NSString *kStateDictTabstops;
extern NSString *kStateDictCursorMode;
extern NSString *kStateDictInsertMode;
extern NSString *kStateDictKCursorMode;
extern NSString *kStateDictKKeypadMode;
extern NSString *kStateDictWrapMode;
extern NSString *kStateDictMouseStandardMode;
extern NSString *kStateDictMouseButtonMode;
extern NSString *kStateDictMouseAnyMode;
extern NSString *kStateDictMouseUTF8Mode;
extern NSString *kStateDictMouseSGRMode;  // tmux 3.1+
extern NSString *kStateDictBracketedPasteMode;  // Requires tmux patch (not yet in any release)
extern NSString *kStateDictPaneKeyMode;  // tmux 3.5+; parsed by TmuxPaneKeyMode.swift
extern NSString *kStateDictScrollOnClear;  // tmux 3.3+; 1 or 0
extern NSString *kStateDictHistoryScrolled;  // Not yet in any tmux release; empty when unsupported
extern NSString *kStateDictAltSavedWidth;  // Not yet in any tmux release; empty when unsupported
extern NSString *kStateDictAltSavedHeight;  // Not yet in any tmux release; empty when unsupported

@interface TmuxStateParser : NSObject

+ (NSString *)format;
+ (TmuxStateParser *)sharedInstance;
- (NSMutableDictionary *)parsedStateFromString:(NSString *)layout
                                     forPaneId:(int)paneId
                              workAroundTabBug:(BOOL)workAroundTabBug;

@end
