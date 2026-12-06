//
//  iTermSmartCursorColor.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 10/28/17.
//

#import <Foundation/Foundation.h>

#import "ScreenChar.h"

@class iTermBidiDisplayInfo;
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

// The cells drawn above, left, right and below the cursor. `cursorCoord` is the column where the
// cursor's cell is stored and the cursor's screen row; `visualColumn` is the column where the
// cursor is drawn, which differs on a line with right-to-left text. `lineSource` returns the
// cells of a screen row, or nil for a row that is not shown. `bidiInfoSource`, when given,
// returns the bidi information of a screen row whose cells are reordered for display, or nil.
// `externalAttributesSource`, when given, returns the external attributes of a screen row; a
// neighbor with a dual-mode background then gets the variant for the current appearance, dark
// when `darkMode` is YES, as the cells' backgrounds are drawn.
+ (iTermCursorNeighbors)neighborsForCursorAtCoord:(VT100GridCoord)cursorCoord
                                     visualColumn:(int)visualColumn
                                         gridSize:(VT100GridSize)gridSize
                                         darkMode:(BOOL)darkMode
                                       lineSource:(const screen_char_t *(^ NS_NOESCAPE)(int))lineSource
                         externalAttributesSource:(id<iTermExternalAttributeIndexReading> (^NS_NOESCAPE)(int))externalAttributesSource
                                   bidiInfoSource:(iTermBidiDisplayInfo *(^NS_NOESCAPE)(int))bidiInfoSource
    NS_SWIFT_NAME(neighbors(cursorCoord:visualColumn:gridSize:darkMode:lineSource:externalAttributesSource:bidiInfoSource:));

- (NSColor *)backgroundColorForCharacter:(screen_char_t)screenChar;

- (NSColor *)textColorForCharacter:(screen_char_t)screenChar
                  regularTextColor:(NSColor *)proposedForeground
              smartBackgroundColor:(NSColor *)backgroundColor;

@end
