#import "iTermMetalPerFrameStateTestHelper.h"

#import "iTermData.h"
#import "iTermMetalGlue.h"
#import "iTermMetalGlyphKey.h"
#import "iTermMetalPerFrameState.h"
#import "PTYTextView.h"
#import "ScreenCharArray.h"
#import "VT100Screen.h"

@implementation iTermMetalPerFrameStateTestHelper {
    iTermMetalGlue *_glue;
    iTermMetalPerFrameState *_state;
    CGContextRef _context;
}

- (instancetype)initWithTextView:(PTYTextView *)textView screen:(VT100Screen *)screen {
    self = [super init];
    if (self) {
        _glue = [[iTermMetalGlue alloc] init];
        _glue.textView = textView;
        _glue.screen = screen;
        // The context the glue's delegate would give for rasterizing glyphs.
        CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        _context = CGBitmapContextCreate(NULL, 64, 64, 8, 64 * 4, colorSpace, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(colorSpace);
        _state = [[iTermMetalPerFrameState alloc] initWithTextView:textView
                                                            screen:screen
                                                              glue:(id<iTermMetalPerFrameStateDelegate>)_glue
                                                           context:_context
                                           attributedStringBuilder:[_glue newAttributedStringBuilder]
                                                    rowOutputCache:nil];
    }
    return self;
}

- (void)dealloc {
    if (_context) {
        CGContextRelease(_context);
    }
}

- (NSInteger)numberOfRows {
    return _state.gridSize.height;
}

- (VT100GridCoord)cursorCoord {
    return [_state metalDriverCursorInfo].coord;
}

- (BOOL)cursorVisible {
    return [_state metalDriverCursorInfo].cursorVisible;
}

- (vector_float4)cursorCellBackgroundColor {
    return [_state metalDriverCursorInfo].backgroundColor;
}

- (BOOL)copyModeCursorDoubleWidth {
    return [_state metalDriverCursorInfo].copyModeCursorDoubleWidth;
}

- (iTermCursorNeighbors)cursorNeighbors {
    return [_state cursorNeighbors];
}

- (NSDictionary<NSNumber *, NSNumber *> *)thinStrokesOfGlyphsInRow:(int)row {
    const int width = _state.gridSize.width;
    iTermGlyphKeyData *keysData = [iTermGlyphKeyData dataOfLength:sizeof(iTermMetalGlyphKey) * width];
    iTermAttributesData *attributesData = [iTermAttributesData dataOfLength:sizeof(iTermMetalGlyphAttributes) * width];
    NSMutableData *backgrounds = [NSMutableData dataWithLength:sizeof(iTermMetalBackgroundColorRLE) * width];
    NSUInteger glyphKeyCount = 0;
    int rleCount = 0;
    iTermMarkStyle markStyle;
    BOOL hoverState = NO;
    BOOL lineStyleMark = NO;
    int lineStyleMarkRightInset = 0;
    int drawableGlyphs = 0;
    NSDate *date = nil;
    BOOL belongsToBlock = NO;
    BOOL hasUnderlineOrStrikethrough = NO;
    [_state metalGetGlyphKeysData:keysData
                    glyphKeyCount:&glyphKeyCount
                       attributes:attributesData.mutableBytes
                        imageRuns:[NSMutableArray array]
                   kittyImageRuns:[NSMutableArray array]
                       background:backgrounds.mutableBytes
                         rleCount:&rleCount
                        markStyle:&markStyle
                       hoverState:&hoverState
                    lineStyleMark:&lineStyleMark
          lineStyleMarkRightInset:&lineStyleMarkRightInset
                              row:row
                            width:width
                         bidiInfo:[_state screenCharArrayForRow:row].bidiInfo
                   drawableGlyphs:&drawableGlyphs
                             date:&date
                   belongsToBlock:&belongsToBlock
      hasUnderlineOrStrikethrough:&hasUnderlineOrStrikethrough];
    NSMutableDictionary<NSNumber *, NSNumber *> *result = [NSMutableDictionary dictionary];
    const iTermMetalGlyphKey *keys = keysData.basePointer;
    for (NSUInteger i = 0; i < glyphKeyCount; i++) {
        result[@(keys[i].visualColumn)] = @(keys[i].thinStrokes);
    }
    return result;
}

@end
