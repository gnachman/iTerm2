#import "iTermCursorGuideRenderer.h"
#import "DebugLogging.h"
#import "iTermSharedImageStore.h"
#import "NSObject+iTerm.h"

@interface iTermCursorGuideRendererTransientState()
@property (nonatomic, strong) id<MTLTexture> texture;
@property (nonatomic) int row;
@property (nonatomic, readonly) int scissorRectCount;
@property (nonatomic, readonly) const MTLScissorRect *scissorRects;
@end

@implementation iTermCursorGuideRendererTransientState {
    int _row;
    MTLScissorRect _scissorRects[iTermCursorGuideMaximumScissorRects];
    int _scissorRectCount;
}

- (void)setRow:(int)row {
    _row = row;
}

- (void)setScissorRects:(const MTLScissorRect * _Nullable)rects count:(int)count {
    _scissorRectCount = MAX(0, MIN(count, iTermCursorGuideMaximumScissorRects));
    for (int i = 0; i < _scissorRectCount; i++) {
        _scissorRects[i] = rects[i];
    }
}

- (int)scissorRectCount {
    return _scissorRectCount;
}

- (const MTLScissorRect *)scissorRects {
    return _scissorRects;
}

- (void)initializeVerticesWithPool:(iTermMetalBufferPool *)verticesPool {
    CGSize cellSize = self.cellConfiguration.cellSize;
    VT100GridSize gridSize = self.cellConfiguration.gridSize;

    const CGRect quad = CGRectMake(0,
                                   self.margins.top + (gridSize.height - self.row - 1) * cellSize.height,
                                   self.configuration.viewportSize.x,
                                   cellSize.height);
    const CGRect textureFrame = CGRectMake(0, 0, 1, 1);
    const iTermVertex vertices[] = {
        // Pixel Positions                              Texture Coordinates
        { { CGRectGetMaxX(quad), CGRectGetMinY(quad) }, { CGRectGetMaxX(textureFrame), CGRectGetMinY(textureFrame) } },
        { { CGRectGetMinX(quad), CGRectGetMinY(quad) }, { CGRectGetMinX(textureFrame), CGRectGetMinY(textureFrame) } },
        { { CGRectGetMinX(quad), CGRectGetMaxY(quad) }, { CGRectGetMinX(textureFrame), CGRectGetMaxY(textureFrame) } },

        { { CGRectGetMaxX(quad), CGRectGetMinY(quad) }, { CGRectGetMaxX(textureFrame), CGRectGetMinY(textureFrame) } },
        { { CGRectGetMinX(quad), CGRectGetMaxY(quad) }, { CGRectGetMinX(textureFrame), CGRectGetMaxY(textureFrame) } },
        { { CGRectGetMaxX(quad), CGRectGetMaxY(quad) }, { CGRectGetMaxX(textureFrame), CGRectGetMaxY(textureFrame) } },
    };
    self.vertexBuffer = [verticesPool requestBufferFromContext:self.poolContext
                                                     withBytes:vertices
                                                checkIfChanged:YES];
}

- (void)writeDebugInfoToFolder:(NSURL *)folder {
    [super writeDebugInfoToFolder:folder];
    [[NSString stringWithFormat:@"row=%@", @(_row)] writeToURL:[folder URLByAppendingPathComponent:@"state.txt"]
                                                    atomically:NO
                                                      encoding:NSUTF8StringEncoding
                                                         error:NULL];
}

@end

@implementation iTermCursorGuideRenderer {
    iTermMetalCellRenderer *_cellRenderer;
    id<MTLTexture> _texture;
    NSColor *_color;
    CGSize _lastCellSize;
    NSColorSpace *_colorSpace;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device {
    self = [super init];
    if (self) {
        _color = [[NSColor blueColor] colorWithAlphaComponent:0.7];
        _cellRenderer = [[iTermMetalCellRenderer alloc] initWithDevice:device
                                                    vertexFunctionName:@"iTermCursorGuideVertexShader"
                                                  fragmentFunctionName:@"iTermCursorGuideFragmentShader"
                                                              blending:[iTermMetalBlending compositeSourceOver]
                                                        piuElementSize:0
                                                   transientStateClass:[iTermCursorGuideRendererTransientState class]];
    }
    return self;
}

- (BOOL)rendererDisabled {
    return NO;
}

- (iTermMetalFrameDataStat)createTransientStateStat {
    return iTermMetalFrameDataStatPqCreateCursorGuideTS;
}

- (nullable __kindof iTermMetalRendererTransientState *)createTransientStateForCellConfiguration:(iTermCellRenderConfiguration *)configuration
                                                                                   commandBuffer:(id<MTLCommandBuffer>)commandBuffer {
    if (!_enabled) {
        return nil;
    }
    __kindof iTermMetalCellRendererTransientState * _Nonnull transientState =
        [_cellRenderer createTransientStateForCellConfiguration:configuration
                                                  commandBuffer:commandBuffer];
    [self initializeTransientState:transientState];
    return transientState;
}

- (void)initializeTransientState:(iTermCursorGuideRendererTransientState *)tState {
    if (!CGSizeEqualToSize(tState.cellConfiguration.cellSize, _lastCellSize) ||
        ![NSObject object:tState.configuration.colorSpace isEqualToObject:_colorSpace]) {
        _texture = [self newCursorGuideTextureWithTransientState:tState];
        _lastCellSize = tState.cellConfiguration.cellSize;
        _colorSpace = tState.configuration.colorSpace;
    }
    tState.texture = _texture;
}

- (void)setColor:(NSColor *)color {
    if (color == _color || [color isEqual:_color]) {
        return;
    }
    _color = color;

    // Invalidate cell size so the texture gets created again
    _lastCellSize = CGSizeZero;
}

- (void)drawWithFrameData:(iTermMetalFrameData *)frameData
           transientState:(__kindof iTermMetalCellRendererTransientState *)transientState {
    iTermCursorGuideRendererTransientState *tState = transientState;
    if (tState.row < 0) {
        // Cursor is offscreen. We set it to -1 to signal this.
        return;
    }

    // The guide can be drawn twice in a frame, in two parts around a block cursor; the vertices
    // are the same both times.
    if (!tState.vertexBuffer) {
        [tState initializeVerticesWithPool:_cellRenderer.verticesPool];
    }
    id<MTLRenderCommandEncoder> encoder = frameData.renderEncoder;
    const int scissorRectCount = tState.scissorRectCount;
    // The cell renderer sets its own scissor rectangle for suppressed heights, which would
    // replace the first rectangle here, so a clipped draw is skipped rather than drawn unclipped.
    if (scissorRectCount > 0 && (tState.suppressedTopHeight > 0 || tState.suppressedBottomHeight > 0)) {
        DLog(@"Not drawing a clipped cursor guide with suppressed heights %@, %@",
             @(tState.suppressedTopHeight), @(tState.suppressedBottomHeight));
        return;
    }
    if (scissorRectCount > 0) {
        [encoder setScissorRect:tState.scissorRects[0]];
    }
    [_cellRenderer drawWithTransientState:tState
                            renderEncoder:encoder
                         numberOfVertices:6
                             numberOfPIUs:0
                            vertexBuffers:@{ @(iTermVertexInputIndexVertices): tState.vertexBuffer }
                          fragmentBuffers:@{}
                                 textures:@{ @(iTermTextureIndexPrimary): tState.texture } ];
    if (scissorRectCount == 0) {
        return;
    }
    // The pipeline, buffers and texture stay bound, so each further rectangle needs only its
    // scissor rectangle and a draw call.
    for (int i = 1; i < scissorRectCount; i++) {
        [encoder setScissorRect:tState.scissorRects[i]];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
    }
    const vector_uint2 viewportSize = tState.configuration.viewportSize;
    [encoder setScissorRect:(MTLScissorRect){ .x = 0, .y = 0, .width = viewportSize.x, .height = viewportSize.y }];
}

#pragma mark - Private

- (id<MTLTexture>)newCursorGuideTextureWithTransientState:(iTermCursorGuideRendererTransientState *)tState {
    NSImage *image = [[NSImage alloc] initWithSize:tState.cellConfiguration.cellSize];

    [image lockFocus];
    {
        [_color set];
        NSRect rect = NSMakeRect(0,
                                 0,
                                 tState.cellConfiguration.cellSize.width,
                                 tState.cellConfiguration.cellSize.height);
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);

        rect.size.height = tState.cellConfiguration.scale;
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);

        rect.origin.y += tState.cellConfiguration.cellSize.height - tState.cellConfiguration.scale;
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
    }
    [image unlockFocus];

    return [_cellRenderer textureFromImage:[iTermImageWrapper withImage:image]
                                   context:tState.poolContext
                                colorSpace:tState.configuration.colorSpace];
}

@end
