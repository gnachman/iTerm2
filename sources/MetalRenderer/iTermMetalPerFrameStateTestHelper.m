#import "iTermMetalPerFrameStateTestHelper.h"

#import "iTermMetalGlue.h"
#import "iTermMetalPerFrameState.h"
#import "PTYTextView.h"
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

@end
