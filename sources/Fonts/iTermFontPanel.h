//
//  iTermFontPanel.h
//  iTerm
//
//  Created by George Nachman on 3/18/12.
//  Copyright (c) 2012 Georgetech. All rights reserved.
//

#import <AppKit/AppKit.h>

// The modes that iTermFontPanel offers, and that a responder returns from
// -validModesForFontPanel: to offer the same ones.
static const NSFontPanelModeMask kValidModesForFontPanel = (NSFontPanelModeMaskFace |
                                                            NSFontPanelModeMaskSize |
                                                            NSFontPanelModeMaskCollection);
