//
//  iTermBackgroundColorRun.h
//  iTerm2
//
//  Created by George Nachman on 3/10/15.
//
//

#import <Cocoa/Cocoa.h>
#import "ScreenChar.h"

@class iTermBidiDisplayInfo;
@class iTermBoxedBackgroundColorRun;
@class iTermColumnGeometry;
@class iTermTextExtractor;
@protocol iTermExternalAttributeIndexReading;

typedef struct {
    NSRange modelRange;
    NSRange visualRange;
    int bgColor;
    int bgGreen;
    int bgBlue;
    ColorMode bgColorMode;
    BOOL selected;
    BOOL isMatch;
    // Because subpixel AA only works with "atop" blending, we have to blend fg & bg before drawing.
    // Although I would rather draw an fg with 50% alpha, that won't look good with subpixel AA.
    // This introduces a per-cell dependency between fg & bg. In order to not lose the optimization
    // where we only use unprocessed colors, track this so we don't merge background runs when faint
    // text is present.
    BOOL beneathFaintText;
} iTermBackgroundColorRun;

// NOTE: This does not compare the ranges.
NS_INLINE BOOL iTermBackgroundColorRunsEqual(const iTermBackgroundColorRun *a,
                                             const iTermBackgroundColorRun *b) {
    return (a->bgColor == b->bgColor &&
            a->bgGreen == b->bgGreen &&
            a->bgBlue == b->bgBlue &&
            a->bgColorMode == b->bgColorMode &&
            a->selected == b->selected &&
            a->isMatch == b->isMatch &&
            a->beneathFaintText == b->beneathFaintText);
}

// Sets `run`'s colors and flags to those of the run that +backgroundRunsInLine:... would make for
// the cell at logical column `x` alone. Its ranges are left alone.
void iTermBackgroundColorRunSetFromCell(iTermBackgroundColorRun *run,
                                        const screen_char_t *line,
                                        int x,
                                        NSIndexSet *selectedIndexes,
                                        NSData *matches,
                                        id<iTermExternalAttributeIndexReading> eaIndex,
                                        BOOL darkMode);

// A collection of color runs for a single line, along with info about the line itself.
@interface iTermBackgroundColorRunsInLine : NSObject

// y coordinate to draw at
@property(nonatomic, assign) CGFloat y;

// Line number to draw at (row - scrollbackOverflow)
@property(nonatomic, assign) int line;
// Line number the values came from. Usually the same as `line` except for
// offscreen command lines.
@property(nonatomic, assign) int sourceLine;

@property(nonatomic, retain) NSArray<iTermBoxedBackgroundColorRun *> *array;
@property(nonatomic, assign) NSInteger numberOfEquivalentRows;

// YES when the drawing of this line may have to show the image of a kitty Unicode placeholder
// cell. Only +backgroundRunsInLine:... sets it. It is YES when a cell in the range that method
// walks has both the image and virtualPlaceholder flags, and always on a line with bidi info,
// because the walked range of a reordered line does not bound the columns being drawn. The
// text view's drawing walks each line from column 0 to beyond the right edge of every rect
// being drawn, so a placeholder after the walked range of a line without bidi info lies outside
// the clip and shows nothing. Instances made in any other way leave it NO, so they may stand
// only for lines whose placeholder images are not drawn, as +defaultRunOfLength:row:y: does for
// lines that may not be drawn.
@property(nonatomic, assign) BOOL mayHaveKittyPlaceholder;
// The legacy renderer works these out once per row and frame, for both its background and text
// passes. complexRange is the row's iTermRangeOfCellsNeedingShaping, or location NSNotFound (the
// default) when the row has bidi info or wasn't scanned. columnGeometry is where the row's columns
// are drawn when it is laid out at natural width, or nil when every column is one cell wide.
@property(nonatomic, assign) NSRange complexRange;
@property(nonatomic, retain) iTermColumnGeometry *columnGeometry;

// Creates a new autoreleased iTermBackgroundColorRunsInLine object that's ready to use.
// Fills in *anyBlinkPtr with YES if some character in the range is blinking.
//
// Pass eaIndex when cells may carry dual-mode (ColorModeExternal) backgrounds;
// darkMode selects which appearance variant is used to build the run keys, so
// runs coalesce by the actually-rendered color.
+ (instancetype)backgroundRunsInLine:(const screen_char_t *)theLine
                          lineLength:(int)width
                    sourceLineNumber:(int)sourceLineNumber
                   displayLineNumber:(int)displayLineNumber
                     selectedIndexes:(NSIndexSet *)selectedIndexes
                         withinRange:(NSRange)charRange
                             matches:(NSData *)matches
                            anyBlink:(BOOL *)anyBlinkPtr
                                   y:(CGFloat)y  // Value for self.y
                                bidi:(iTermBidiDisplayInfo *)bidi
                             eaIndex:(id<iTermExternalAttributeIndexReading>)eaIndex
                            darkMode:(BOOL)darkMode;

+ (instancetype)defaultRunOfLength:(int)width
                               row:(int)row
                                 y:(CGFloat)y;

- (iTermBackgroundColorRun *)runAtVisualIndex:(int)i;
- (iTermBackgroundColorRun *)lastRun;

@end

// An NSObject wrapper for a color run with an optional NSColor.
@interface iTermBoxedBackgroundColorRun : NSObject
@property(nonatomic, readonly) iTermBackgroundColorRun *valuePointer;
@property(nonatomic, retain) NSColor *backgroundColor;
@property(nonatomic, retain) NSColor *unprocessedBackgroundColor;
@property(nonatomic, readonly) BOOL isDefault;

+ (instancetype)boxedBackgroundColorRunWithValue:(iTermBackgroundColorRun)value;
- (BOOL)isAdjacentToVisualColumn:(int)c;
- (void)extendWithVisualColumn:(int)c;

@end

