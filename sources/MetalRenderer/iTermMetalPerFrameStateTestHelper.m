#import "iTermMetalPerFrameStateTestHelper.h"

#import <objc/runtime.h>

#import "DebugLogging.h"
#import "iTermData.h"
#import "iTermMetalGlue.h"
#import "iTermMetalGlyphKey.h"
#import "iTermMetalPerFrameState.h"
#import "PTYTextView.h"
#import "ScreenCharArray.h"
#import "VT100Screen.h"

static struct objc_method_description iTermMetalPerFrameStateTestHelperDelegateMethod(SEL sel) {
    Protocol *proto = @protocol(PTYTextViewDelegate);
    struct objc_method_description d = protocol_getMethodDescription(proto, sel, YES, YES);
    if (d.name != NULL) {
        return d;
    }
    return protocol_getMethodDescription(proto, sel, NO, YES);
}

// Stands in for the session that is a text view's delegate, as the focused session: it draws
// its cursor filled in and is the active session. Every other method of PTYTextViewDelegate
// returns zero. Unlike a nil delegate, it also claims to implement every optional method.
@interface iTermMetalPerFrameStateTestHelperFocusedDelegate : NSObject
@end

@implementation iTermMetalPerFrameStateTestHelperFocusedDelegate

- (BOOL)textViewShouldDrawFilledInCursor {
    return YES;
}

- (BOOL)textViewIsActiveSession {
    return YES;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) {
        return YES;
    }
    return iTermMetalPerFrameStateTestHelperDelegateMethod(aSelector).name != NULL;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    NSMethodSignature *signature = [super methodSignatureForSelector:aSelector];
    if (signature) {
        return signature;
    }
    const struct objc_method_description d = iTermMetalPerFrameStateTestHelperDelegateMethod(aSelector);
    if (d.types != NULL) {
        return [NSMethodSignature signatureWithObjCTypes:d.types];
    }
    return nil;
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    const NSUInteger length = invocation.methodSignature.methodReturnLength;
    if (length > 0) {
        void *buffer = calloc(1, length);
        [invocation setReturnValue:buffer];
        free(buffer);
    }
}

@end

// The per-frame state on a display with a fixed potential EDR headroom and with the cursor at a
// fixed point of its Smooth Blink fade, since there is no window to give the headroom and a fade
// depends on the time.
@interface iTermMetalPerFrameStateOnFixedDisplay : iTermMetalPerFrameState
@end

@implementation iTermMetalPerFrameStateOnFixedDisplay {
    CGFloat _headroom;
    CGFloat _fadeAlpha;
}

- (instancetype)initWithTextView:(PTYTextView *)textView
                          screen:(VT100Screen *)screen
                            glue:(id<iTermMetalPerFrameStateDelegate>)glue
                         context:(CGContextRef)context
         attributedStringBuilder:(iTermAttributedStringBuilder *)attributedStringBuilder
                        headroom:(CGFloat)headroom
                       fadeAlpha:(CGFloat)fadeAlpha {
    // The superclass's initializer builds the frame and asks for these values while it does, so
    // they are set first.
    _headroom = headroom;
    _fadeAlpha = fadeAlpha;
    return [super initWithTextView:textView
                            screen:screen
                              glue:glue
                           context:context
           attributedStringBuilder:attributedStringBuilder
                    rowOutputCache:nil];
}

- (CGFloat)potentialEDRHeadroomForTextView:(PTYTextView *)textView {
    return _headroom;
}

- (CGFloat)cursorBlinkFadeAlphaWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper {
    return _fadeAlpha;
}

@end

@implementation iTermMetalPerFrameStateTestHelper {
    iTermMetalGlue *_glue;
    iTermMetalPerFrameState *_state;
    CGContextRef _context;
    // Each row is built at most once, as the driver builds it once per frame: building the
    // cursor's row records the colors under the cursor, which may happen only once per frame.
    NSMutableDictionary<NSNumber *, iTermGlyphKeyData *> *_keysDataForRow;
    NSMutableDictionary<NSNumber *, iTermAttributesData *> *_attributesDataForRow;
    NSMutableDictionary<NSNumber *, NSNumber *> *_glyphKeyCountForRow;
}

- (instancetype)initWithTextView:(PTYTextView *)textView screen:(VT100Screen *)screen {
    return [self initWithTextView:textView screen:screen glueDelegate:nil];
}

- (instancetype)initWithTextView:(PTYTextView *)textView
                          screen:(VT100Screen *)screen
                    glueDelegate:(nullable id)glueDelegate {
    ITAssertWithMessage(!glueDelegate || [glueDelegate conformsToProtocol:@protocol(iTermMetalGlueDelegate)],
                        @"%@ is not an iTermMetalGlueDelegate", glueDelegate);
    self = [super init];
    if (self) {
        [self makeGlueAndContextWithTextView:textView screen:screen];
        _glue.delegate = glueDelegate;
        _state = [[iTermMetalPerFrameState alloc] initWithTextView:textView
                                                            screen:screen
                                                              glue:(id<iTermMetalPerFrameStateDelegate>)_glue
                                                           context:_context
                                           attributedStringBuilder:[_glue newAttributedStringBuilder]
                                                    rowOutputCache:nil];
    }
    return self;
}

- (instancetype)initWithTextView:(PTYTextView *)textView
                          screen:(VT100Screen *)screen
                        headroom:(CGFloat)headroom
                       fadeAlpha:(CGFloat)fadeAlpha {
    self = [super init];
    if (self) {
        [self makeGlueAndContextWithTextView:textView screen:screen];
        // The text view does not retain its delegate, so the fake is kept alive here while the
        // frame is built, and the previous delegate is put back before the fake goes away.
        iTermMetalPerFrameStateTestHelperFocusedDelegate *delegate = [[iTermMetalPerFrameStateTestHelperFocusedDelegate alloc] init];
        id<PTYTextViewDelegate> savedDelegate = textView.delegate;
        textView.delegate = (id<PTYTextViewDelegate>)delegate;
        _state = [[iTermMetalPerFrameStateOnFixedDisplay alloc] initWithTextView:textView
                                                                          screen:screen
                                                                            glue:(id<iTermMetalPerFrameStateDelegate>)_glue
                                                                         context:_context
                                                         attributedStringBuilder:[_glue newAttributedStringBuilder]
                                                                        headroom:headroom
                                                                       fadeAlpha:fadeAlpha];
        textView.delegate = savedDelegate;
    }
    return self;
}

- (void)makeGlueAndContextWithTextView:(PTYTextView *)textView screen:(VT100Screen *)screen {
    _keysDataForRow = [NSMutableDictionary dictionary];
    _attributesDataForRow = [NSMutableDictionary dictionary];
    _glyphKeyCountForRow = [NSMutableDictionary dictionary];
    _glue = [[iTermMetalGlue alloc] init];
    _glue.textView = textView;
    _glue.screen = screen;
    // The context the glue's delegate would give for rasterizing glyphs.
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _context = CGBitmapContextCreate(NULL, 64, 64, 8, 64 * 4, colorSpace, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(colorSpace);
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

- (vector_float4)cursorTextColor {
    return [_state metalDriverCursorInfo].textColor;
}

- (vector_float4)cursorCellBackgroundColor {
    return [_state metalDriverCursorInfo].backgroundColor;
}

- (BOOL)drawsBackgroundImage {
    return _state.hasBackgroundImage;
}

- (vector_float4)processedDefaultBackgroundColor {
    return _state.processedDefaultBackgroundColor;
}

- (CGRect)backgroundImageContainerRect {
    return [_state containerRect];
}

- (BOOL)copyModeCursorDoubleWidth {
    return [_state metalDriverCursorInfo].copyModeCursorDoubleWidth;
}

- (iTermCursorNeighbors)cursorNeighbors {
    return [_state cursorNeighbors];
}

// Builds visible row `row` as the driver does, the first time it is asked for, and keeps its glyph
// keys and its per-cell attributes, which are indexed by visual column.
- (void)buildRowIfNeeded:(int)row {
    if (_glyphKeyCountForRow[@(row)] != nil) {
        return;
    }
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
    iTermColumnGeometry *columnGeometry = nil;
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
      hasUnderlineOrStrikethrough:&hasUnderlineOrStrikethrough
                   columnGeometry:&columnGeometry];
    _keysDataForRow[@(row)] = keysData;
    _attributesDataForRow[@(row)] = attributesData;
    _glyphKeyCountForRow[@(row)] = @(glyphKeyCount);
}

// Whether each glyph of visible row `row` has `property`, keyed by the glyph's visual column.
- (NSDictionary<NSNumber *, NSNumber *> *)glyphsInRow:(int)row
                                             property:(BOOL (^NS_NOESCAPE)(const iTermMetalGlyphKey *key))property {
    [self buildRowIfNeeded:row];
    const NSUInteger glyphKeyCount = _glyphKeyCountForRow[@(row)].unsignedIntegerValue;
    const iTermMetalGlyphKey *keys = _keysDataForRow[@(row)].basePointer;
    NSMutableDictionary<NSNumber *, NSNumber *> *result = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < glyphKeyCount; i++) {
        result[@(keys[i].visualColumn)] = @(property(&keys[i]));
    }
    return result;
}

- (NSDictionary<NSNumber *, NSNumber *> *)thinStrokesOfGlyphsInRow:(int)row {
    return [self glyphsInRow:row property:^BOOL(const iTermMetalGlyphKey *key) {
        return key->thinStrokes;
    }];
}

- (NSDictionary<NSNumber *, NSNumber *> *)boldnessOfGlyphsInRow:(int)row {
    return [self glyphsInRow:row property:^BOOL(const iTermMetalGlyphKey *key) {
        return (key->typeface & iTermMetalGlyphKeyTypefaceBold) != 0;
    }];
}

- (vector_float4)foregroundColorInRow:(int)row visualColumn:(int)column {
    [self buildRowIfNeeded:row];
    const iTermMetalGlyphAttributes *attributes = _attributesDataForRow[@(row)].mutableBytes;
    return attributes[column].foregroundColor;
}

@end
