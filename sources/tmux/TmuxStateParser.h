//
//  TmuxStateParser.h
//  iTerm
//
//  Created by George Nachman on 11/30/11.
//  Copyright (c) 2011 Georgetech. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The keys of the dictionary that TmuxStateParser (TmuxStateParser.swift) makes from tmux's
// description of a pane's terminal state. Each is the name of a tmux format variable or option.
// They are set once, to string literals, and never assigned again.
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

NS_ASSUME_NONNULL_END
