//
//  iTermSmartCursorColor.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 10/28/17.
//

#import <Foundation/Foundation.h>

#import "ScreenChar.h"

@protocol iTermExternalAttributeIndexReading;

typedef struct {
    screen_char_t chars[3][3];
    BOOL valid[3][3];
} iTermCursorNeighbors;

@protocol iTermSmartCursorColorDelegate<NSObject>

- (iTermCursorNeighbors)cursorNeighbors;

- (NSColor *)cursorColorForCharacter:(screen_char_t)screenChar
                      wantBackground:(BOOL)wantBackgroundColor
                               muted:(BOOL)muted;

- (NSColor *)cursorColorByDimmingSmartColor:(NSColor *)color;

- (NSColor *)cursorWhiteColor;
- (NSColor *)cursorBlackColor;

@end

@interface iTermSmartCursorColor : NSObject
@property (nonatomic, weak) id<iTermSmartCursorColorDelegate> delegate;

// The cells above, left, right and below the cursor at screen coordinate `cursorCoord`.
// `lineSource` returns the cells of a screen row, or nil for a row that is not shown.
// `externalAttributesSource`, when given, returns the external attributes of a screen row; a
// neighbor with a dual-mode background then gets the variant for the current appearance, dark
// when `darkMode` is YES, as the cells' backgrounds are drawn.
+ (iTermCursorNeighbors)neighborsForCursorAtCoord:(VT100GridCoord)cursorCoord
                                         gridSize:(VT100GridSize)gridSize
                                         darkMode:(BOOL)darkMode
                                       lineSource:(const screen_char_t *(^ NS_NOESCAPE)(int))lineSource
                         externalAttributesSource:(id<iTermExternalAttributeIndexReading> (^NS_NOESCAPE)(int))externalAttributesSource
    NS_SWIFT_NAME(neighbors(cursorCoord:gridSize:darkMode:lineSource:externalAttributesSource:));

- (NSColor *)backgroundColorForCharacter:(screen_char_t)screenChar;

- (NSColor *)textColorForCharacter:(screen_char_t)screenChar
                  regularTextColor:(NSColor *)proposedForeground
              smartBackgroundColor:(NSColor *)backgroundColor;

@end
