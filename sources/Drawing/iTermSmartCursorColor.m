//
//  iTermSmartCursorColor.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 10/28/17.
//

#import "iTermSmartCursorColor.h"

#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermExternalAttributeIndex.h"
#import "iTerm2SharedARC-Swift.h"
#import "NSColor+iTerm.h"

@implementation iTermSmartCursorColor

+ (iTermCursorNeighbors)neighborsForCursorAtCoord:(VT100GridCoord)cursorCoord
                                     visualColumn:(int)visualColumn
                                         gridSize:(VT100GridSize)gridSize
                                         darkMode:(BOOL)darkMode
                                       lineSource:(const screen_char_t *(^NS_NOESCAPE)(int))lineSource
                         externalAttributesSource:(id<iTermExternalAttributeIndexReading> (^NS_NOESCAPE)(int))externalAttributesSource
                                   bidiInfoSource:(iTermBidiDisplayInfo *(^NS_NOESCAPE)(int))bidiInfoSource {
    iTermCursorNeighbors neighbors;
    memset(&neighbors, 0, sizeof(neighbors));
    // The rows above, at and below the cursor, with their bidi information. A line is nil where
    // the row is off the screen or not shown.
    const screen_char_t *lines[3];
    iTermBidiDisplayInfo *bidiInfos[3];
    for (int i = 0; i < 3; i++) {
        const int y = cursorCoord.y + i - 1;
        lines[i] = (y >= 0 && y < gridSize.height) ? lineSource(y) : nil;
        bidiInfos[i] = (lines[i] && bidiInfoSource) ? bidiInfoSource(y) : nil;
    }
    const screen_char_t *cursorLine = lines[1];
    // On a double-width character, or on a character of a double-width line, the cursor covers
    // the character's second cell too, which is stored right after the character's own.
    const int secondX = cursorCoord.x + 1;
    const BOOL doubleWidth = (cursorLine && secondX >= 0 && secondX < gridSize.width &&
                              (ScreenCharIsDWC_RIGHT(cursorLine[secondX]) ||
                               ScreenCharIsDWL_SPACER(cursorLine[secondX])));
    // Each neighbor's place in `neighbors` and the column where it is drawn. On a row with
    // right-to-left text a cell is drawn in another column than it is stored in, so the
    // neighbors are found by the columns where cells are drawn.
    const struct {
        int yi;
        int xi;
        int visualColumn;
    } places[] = {
        { 0, 1, visualColumn },                          // Above
        { 1, 0, visualColumn - 1 },                      // Left
        { 1, 2, visualColumn + (doubleWidth ? 2 : 1) },  // Right
        { 2, 1, visualColumn }                           // Below
    };
    for (size_t i = 0; i < sizeof(places) / sizeof(*places); i++) {
        const int yi = places[i].yi;
        const int xi = places[i].xi;
        const screen_char_t *line = lines[yi];
        const int visualX = places[i].visualColumn;
        if (!line || visualX < 0 || visualX >= gridSize.width) {
            continue;
        }
        const int x = [iTermBidiDisplayInfo logicalColumnForVisualColumn:visualX info:bidiInfos[yi]];
        if (x < 0 || x >= gridSize.width) {
            continue;
        }
        screen_char_t c = line[x];
        if (c.backgroundColorMode == ColorModeExternal && externalAttributesSource) {
            // The cell holds the light variant of a dual-mode background. The pair is in its
            // external attribute.
            c = iTermMetalCellWithResolvedBackground(c, externalAttributesSource(cursorCoord.y + yi - 1)[x], darkMode);
        }
        neighbors.chars[yi][xi] = c;
        neighbors.valid[yi][xi] = YES;
    }
    return neighbors;
}


- (NSColor *)backgroundColorForCharacter:(screen_char_t)screenChar {
    iTermCursorNeighbors neighbors = [self.delegate cursorNeighbors];
    NSColor *bgColor = [self.delegate cursorColorForCharacter:screenChar
                                               wantBackground:NO
                                                        muted:NO];

    NSMutableArray* constraints = [NSMutableArray arrayWithCapacity:2];
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            if (neighbors.valid[y][x]) {
                [constraints addObject:@([self brightnessOfCharBackground:neighbors.chars[y][x]])];
            }
        }
    }
    CGFloat bgBrightness = [bgColor perceivedBrightness];
    if ([self minimumDistanceOf:bgBrightness fromAnyValueIn:constraints] <
        [iTermAdvancedSettingsModel smartCursorColorBgThreshold]) {
        CGFloat b = [self farthestValueFromAnyValueIn:constraints];
        bgColor = [NSColor colorWithCalibratedRed:b green:b blue:b alpha:1];
    }
    return [[self.delegate cursorColorByDimmingSmartColor:bgColor] colorWithAlphaComponent:1];
}

- (NSColor *)textColorForCharacter:(screen_char_t)screenChar
                  regularTextColor:(NSColor *)proposedForeground
              smartBackgroundColor:(NSColor *)backgroundColor {
    proposedForeground = [proposedForeground colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
    return [self overrideColorForSmartCursorWithForegroundColor:proposedForeground
                                                backgroundColor:backgroundColor];
}

#pragma mark - Private

// Return the value in 'values' closest to target.
- (CGFloat)minimumDistanceOf:(CGFloat)target fromAnyValueIn:(NSArray*)values {
    CGFloat md = 1;
    for (NSNumber* n in values) {
        CGFloat dist = fabs(target - [n doubleValue]);
        if (dist < md) {
            md = dist;
        }
    }
    return md;
}

// Return the value between 0 and 1 that is farthest from any value in 'constraints'.
- (CGFloat)farthestValueFromAnyValueIn:(NSArray*)constraints {
    if ([constraints count] == 0) {
        return 0;
    }

    NSArray* sortedConstraints = [constraints sortedArrayUsingSelector:@selector(compare:)];
    double minVal = [[sortedConstraints objectAtIndex:0] doubleValue];
    double maxVal = [[sortedConstraints lastObject] doubleValue];

    CGFloat bestDistance = 0;
    CGFloat bestValue = -1;
    CGFloat prev = [[sortedConstraints objectAtIndex:0] doubleValue];
    for (NSNumber* np in sortedConstraints) {
        CGFloat n = [np doubleValue];
        const CGFloat dist = fabs(n - prev) / 2;
        if (dist > bestDistance) {
            bestDistance = dist;
            bestValue = (n + prev) / 2;
        }
        prev = n;
    }
    if (minVal > bestDistance) {
        bestValue = 0;
        bestDistance = minVal;
    }
    if (1 - maxVal > bestDistance) {
        bestValue = 1;
        bestDistance = 1 - maxVal;
    }
    DLog(@"Best distance is %f", (float)bestDistance);

    return bestValue;
}

- (double)brightnessOfCharBackground:(screen_char_t)c {
    return [[self backgroundColorForChar:c] perceivedBrightness];
}

- (NSColor *)backgroundColorForChar:(screen_char_t)c {
    c.bold = NO;
    c.faint = NO;
    return [self.delegate cursorColorForCharacter:c wantBackground:YES muted:YES];
}

- (NSColor *)overrideColorForSmartCursorWithForegroundColor:(NSColor *)proposedForeground
                                            backgroundColor:(NSColor *)backgroundColor {
    CGFloat fgBrightness = [proposedForeground perceivedBrightness];
    CGFloat bgBrightness = [backgroundColor perceivedBrightness];
    const double threshold = [iTermAdvancedSettingsModel smartCursorColorFgThreshold];
    if (fabs(fgBrightness - bgBrightness) < threshold) {
        // Foreground and background are very similar. Just use black and
        // white.
        if (bgBrightness < 0.5) {
            return [self.delegate cursorWhiteColor];
        } else {
            return [self.delegate cursorBlackColor];
        }
    } else {
        return proposedForeground;
    }
}

@end
