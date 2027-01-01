//
//  URLAction.h
//  iTerm
//
//  Created by George Nachman on 12/14/13.
//
//

#import <Foundation/Foundation.h>

// The kinds of URLAction (see URLAction.swift). The enumeration is declared
// in Objective-C so that Objective-C code keeps the kURLAction case names and
// can use the type without importing the generated Swift header.
typedef NS_ENUM(NSInteger, URLActionType) {
    kURLActionOpenURL,
    kURLActionSmartSelectionAction,
    kURLActionOpenExistingFile,
    kURLActionOpenImage,
    kURLActionSecureCopyFile,
    kURLActionShowCommandInfo,
};
