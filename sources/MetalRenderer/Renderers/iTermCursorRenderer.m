#import "iTermCursorRenderer.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermCursor.h"
#import "iTermMetalBufferPool.h"
#import "iTermSharedImageStore.h"
#import "NSColor+iTerm.h"
#import "NSImage+iTerm.h"

NS_ASSUME_NONNULL_BEGIN

@interface iTermCursorRenderer()
@property (nonatomic, readonly) iTermMetalCellRenderer *cellRenderer;
@property (nonatomic, strong) NSColorSpace *colorSpace;
@end

@interface iTermFrameCursorRenderer()
// Textures by size and scale for cachedColor in colorSpace. The size is the quad's, in pixels,
// and the scale sets the width of the lines. A cursor moving between single- and double-width
// cells uses two sizes; the cache is emptied when it would hold more than
// iTermFrameCursorTextureCacheLimit.
@property (nonatomic, strong) NSMutableDictionary<NSArray<NSNumber *> *, id<MTLTexture>> *cachedTextures;
@property (nonatomic) NSColor *cachedColor;
@property (nonatomic, readwrite) NSInteger numberOfTexturesMade;
@end

static const NSUInteger iTermFrameCursorTextureCacheLimit = 4;

@interface iTermCopyModeCursorRenderer()
@property (nonatomic, strong) id<MTLTexture> cachedTexture;
@property (nonatomic) CGSize cachedTextureSize;
@property (nonatomic) NSColor *cachedColor;
@end

@interface iTermCursorRendererTransientState()
@property (nonatomic, readonly) CGFloat cursorHeight;
@end

@interface iTermKeyCursorRenderer()
@property (nonatomic, strong) id<MTLTexture> cachedTexture;
@property (nonatomic) CGSize cachedTextureSize;
@end

@implementation iTermCursorRendererTransientState

- (instancetype)initWithConfiguration:(__kindof iTermRenderConfiguration *)configuration {
    self = [super initWithConfiguration:configuration];
    if (self) {
        _fadeAlpha = 1.0;
        _widthInCells = -1;
    }
    return self;
}

- (CGFloat)effectiveWidthInCells {
    if (_widthInCells >= 0) {
        return _widthInCells;
    }
    return _doubleWidth ? 2 : 1;
}

- (void)writeDebugInfoToFolder:(NSURL *)folder {
    [super writeDebugInfoToFolder:folder];
    NSString *s = [NSString stringWithFormat:
                   @"color=%@\n"
                   @"coord=%@",
                   self.color,
                   VT100GridCoordDescription(_coord)];
    [s writeToURL:[folder URLByAppendingPathComponent:@"state.txt"]
       atomically:NO
         encoding:NSUTF8StringEncoding
            error:NULL];
}

- (CGFloat)cursorHeight {
    return iTermCursorHeightForCellConfiguration(self.cellConfiguration);
}

@end

CGFloat iTermCursorHeightForCellConfiguration(iTermCellRenderConfiguration *cellConfiguration) {
    if ([iTermAdvancedSettingsModel fullHeightCursor]) {
        return MAX(cellConfiguration.cellSize.height, cellConfiguration.cellSizeWithoutSpacing.height);
    } else {
        return MIN(cellConfiguration.cellSize.height, cellConfiguration.cellSizeWithoutSpacing.height);
    }
}

CGPoint iTermCursorOriginForCellConfiguration(iTermCellRenderConfiguration *cellConfiguration,
                                              VT100GridCoord coord,
                                              CGPoint pixelOffset,
                                              CGFloat cursorHeight) {
    const CGFloat rowNumber = (cellConfiguration.gridSize.height - coord.y - 1);
    const CGSize cellSize = cellConfiguration.cellSize;
    const CGSize cellSizeWithoutSpacing = cellConfiguration.cellSizeWithoutSpacing;
    CGFloat y = rowNumber * cellSize.height;
    if ([iTermAdvancedSettingsModel fullHeightCursor]) {
        y += MIN(0, cellSize.height - cellSizeWithoutSpacing.height);
    } else {
        const CGFloat scale = cellConfiguration.scale;
        y += cellSize.height - MAX(0, round(((cellSize.height - cellSizeWithoutSpacing.height) / 2) / scale) * scale) - cursorHeight;
    }
    return CGPointMake(cellSize.width * coord.x + pixelOffset.x,
                       y - pixelOffset.y);  // Y is flipped in Metal coordinate system
}

CGRect iTermBlockCursorFrame(iTermCellRenderConfiguration *cellConfiguration,
                             VT100GridCoord coord,
                             CGFloat widthInCells,
                             CGPoint pixelOffset) {
    const CGFloat height = iTermCursorHeightForCellConfiguration(cellConfiguration);
    const CGPoint origin = iTermCursorOriginForCellConfiguration(cellConfiguration, coord, pixelOffset, height);
    const CGFloat width = MIN(cellConfiguration.cellSize.width,
                              cellConfiguration.cellSizeWithoutSpacing.width);
    return CGRectMake(origin.x, origin.y, width * widthInCells, height);
}

@interface iTermCopyModeCursorRendererTransientState()
@property (nullable, nonatomic, strong) id<MTLTexture> texture;
@property (nonatomic, weak) iTermCopyModeCursorRenderer *renderer;
@property (nonatomic, readonly) CGSize size;
@end

@interface iTermFrameCursorRendererTransientState : iTermCursorRendererTransientState
@property (nonatomic, weak) iTermFrameCursorRenderer *renderer;
@property (nonatomic, strong) id<MTLTexture> texture;
- (void)updateTexture;
@end

// The width of the hollow frame cursor's lines, in pixels: one point, as the legacy renderer's
// frame.
static CGFloat iTermFrameCursorLineWidth(iTermCellRenderConfiguration *cellConfiguration) {
    return cellConfiguration.scale;
}

@interface iTermKeyCursorRendererTransientState : iTermCursorRendererTransientState
@property (nonatomic, strong) id<MTLTexture> texture;
@end

@implementation iTermCopyModeCursorRendererTransientState {
    NSColor *_color;
}

- (void)writeDebugInfoToFolder:(NSURL *)folder {
    [super writeDebugInfoToFolder:folder];
    NSString *s = [NSString stringWithFormat:@"selecting=%@", _selecting ? @"YES" : @"NO"];
    [s writeToURL:[folder URLByAppendingPathComponent:@"CopyModeState.txt"]
       atomically:NO
         encoding:NSUTF8StringEncoding
            error:NULL];
}

// The arrowhead is centered on the left edge of the cursor's cell and is two cells wide, or four
// when the character in the cell is double width.
- (CGSize)size {
    CGSize size = self.cellConfiguration.cellSize;
    size.width *= self.doubleWidth ? 4 : 2;
    return size;
}

- (iTermImageWrapper *)newImage {
    CGSize size = self.size;
    NSImage *image = [[NSImage alloc] initWithSize:size];

    [image lockFocus];
    const CGFloat heightFraction = 1 / 3.0;
    const CGFloat scale = self.cellConfiguration.scale;
    NSRect rect = NSMakeRect(0,
                             0,
                             size.width,
                             size.height);
    NSRect cursorRect = NSMakeRect(0,
                                   rect.size.height * (1 - heightFraction),
                                   rect.size.width,
                                   size.height * heightFraction);
    const CGFloat r = (self.selecting ? 2 : 1) * scale;

    NSBezierPath *path = [[NSBezierPath alloc] init];
    [path moveToPoint:NSMakePoint(NSMinX(cursorRect), NSMaxY(cursorRect))];
    [path lineToPoint:NSMakePoint(NSMidX(cursorRect) - r, NSMinY(cursorRect))];
    [path lineToPoint:NSMakePoint(NSMidX(cursorRect) - r, NSMinY(rect))];
    [path lineToPoint:NSMakePoint(NSMidX(cursorRect) + r, NSMinY(rect))];
    [path lineToPoint:NSMakePoint(NSMidX(cursorRect) + r, NSMinY(cursorRect))];
    [path lineToPoint:NSMakePoint(NSMaxX(cursorRect), NSMaxY(cursorRect))];
    [path lineToPoint:NSMakePoint(NSMinX(cursorRect), NSMaxY(cursorRect))];
    [_color set];
    [path fill];

    [[NSColor blackColor] set];
    [path setLineWidth:scale];
    [path stroke];
    [image unlockFocus];

    return [iTermImageWrapper withImage:[image it_verticallyFlippedImage]];
}

- (void)setSelecting:(BOOL)selecting {
    _selecting = selecting;
    _color = selecting ? [NSColor colorWithRed:0xc1 / 255.0 green:0xde / 255.0 blue:0xff / 255.0 alpha:1] : [NSColor whiteColor];
    _texture = nil;

    if (_renderer.cachedTexture == nil ||
        ![_color isEqual:_renderer.cachedColor] ||
        !CGSizeEqualToSize(_renderer.cachedTextureSize, self.size)) {
        _renderer.cachedTexture = [_renderer.cellRenderer textureFromImage:[self newImage]
                                                                   context:self.poolContext
                                                                colorSpace:self.configuration.colorSpace];
        _renderer.cachedTextureSize = self.size;
        _renderer.cachedColor = _color;
    }
    _texture = _renderer.cachedTexture;
}


@end

@implementation iTermFrameCursorRendererTransientState

// The size of the frame, in pixels: the quad it is drawn in, which covers both cells of a
// double-width character and is narrower or shorter than the cell when the cell spacing is
// above 100%.
- (CGSize)frameSize {
    return iTermBlockCursorFrame(self.cellConfiguration, self.coord, self.effectiveWidthInCells, self.pixelOffset).size;
}

- (iTermImageWrapper *)newImageOfSize:(CGSize)size {
    NSImage *image = [[NSImage alloc] initWithSize:size];

    [image lockFocus];
    const CGFloat lineWidth = iTermFrameCursorLineWidth(self.cellConfiguration);
    NSRect rect = NSMakeRect(0, 0, size.width, size.height);
    rect = NSInsetRect(rect, lineWidth / 2, lineWidth / 2);
    NSBezierPath *path = [NSBezierPath bezierPathWithRect:rect];
    [path setLineWidth:lineWidth];

    [[NSColor clearColor] setFill];
    [path fill];

    [self.color setStroke];
    [path stroke];

    [image unlockFocus];

    return [iTermImageWrapper withImage:[image it_verticallyFlippedImage]];
}

// Makes the texture for the frame's current color and size, unless the cached one fits. The
// texture is drawn at the size of the quad, so its lines are as wide on every side.
- (void)updateTexture {
    const CGSize size = [self frameSize];
    if (!_renderer.cachedTextures ||
        ![self.color isEqual:_renderer.cachedColor] ||
        ![NSObject object:_renderer.colorSpace isEqualToObject:self.configuration.colorSpace]) {
        _renderer.cachedTextures = [NSMutableDictionary dictionary];
        _renderer.colorSpace = self.configuration.colorSpace;
        _renderer.cachedColor = self.color;
    }
    NSArray<NSNumber *> *key = @[ @(size.width), @(size.height), @(self.cellConfiguration.scale) ];
    id<MTLTexture> texture = _renderer.cachedTextures[key];
    if (!texture) {
        if (_renderer.cachedTextures.count >= iTermFrameCursorTextureCacheLimit) {
            [_renderer.cachedTextures removeAllObjects];
        }
        texture = [_renderer.cellRenderer textureFromImage:[self newImageOfSize:size]
                                                   context:self.poolContext
                                                colorSpace:self.configuration.colorSpace];
        _renderer.numberOfTexturesMade += 1;
        if (texture) {
            _renderer.cachedTextures[key] = texture;
        }
    }
    _texture = texture;
}

@end

@implementation iTermKeyCursorRendererTransientState

- (NSImage *)newImage {
    return [[NSBundle bundleForClass:self.class] imageForResource:@"key"];
}

@end


@interface iTermUnderlineCursorRenderer : iTermCursorRenderer
@end

@interface iTermBarCursorRenderer : iTermCursorRenderer
@end

@interface iTermHorizontalShadowCursorRenderer : iTermUnderlineCursorRenderer
@end

@interface iTermVerticalShadowCursorRenderer : iTermBarCursorRenderer
@end

@interface iTermIMECursorRenderer : iTermBarCursorRenderer
@end

@interface iTermBlockCursorRenderer : iTermCursorRenderer
@end

@implementation iTermCursorRenderer {
@protected
    iTermMetalCellRenderer *_cellRenderer;
    iTermMetalBufferPool *_descriptionPool;
}

+ (instancetype)newUnderlineCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermUnderlineCursorRenderer alloc] initWithDevice:device];
}

+ (instancetype)newBarCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermBarCursorRenderer alloc] initWithDevice:device];
}

+ (instancetype)newIMECursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermIMECursorRenderer alloc] initWithDevice:device];
}

+ (instancetype)newBlockCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermBlockCursorRenderer alloc] initWithDevice:device];
}

+ (instancetype)newCopyModeCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermCopyModeCursorRenderer alloc] initWithDevice:device
                                            vertexFunctionName:@"iTermTextureCursorVertexShader"
                                          fragmentFunctionName:@"iTermTextureCursorFragmentShader"];
}

+ (instancetype)newKeyCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermKeyCursorRenderer alloc] initWithDevice:device
                                       vertexFunctionName:@"iTermTextureCursorVertexShader"
                                     fragmentFunctionName:@"iTermTextureCursorFragmentShader"];
}

+ (instancetype)newFrameCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermFrameCursorRenderer alloc] initWithDevice:device
                                         vertexFunctionName:@"iTermTextureCursorVertexShader"
                                       fragmentFunctionName:@"iTermTextureCursorFragmentShader"];
}

+ (instancetype)newHorizontalShadowCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermHorizontalShadowCursorRenderer alloc] initWithDevice:device];
}

+ (instancetype)newVerticalShadowCursorRendererWithDevice:(id<MTLDevice>)device {
    return [[iTermVerticalShadowCursorRenderer alloc] initWithDevice:device];
}

+ (iTermMetalBlending *)blending {
    return [[iTermMetalBlending alloc] init];
}

- (instancetype)initWithDevice:(id<MTLDevice>)device
            vertexFunctionName:(NSString *)vertexFunctionName
          fragmentFunctionName:(NSString *)fragmentFunctionName {
    self = [super init];
    if (self) {
        _cellRenderer = [[iTermMetalCellRenderer alloc] initWithDevice:device
                                                    vertexFunctionName:vertexFunctionName
                                                  fragmentFunctionName:fragmentFunctionName
                                                              blending:[self.class blending]
                                                        piuElementSize:0
                                                   transientStateClass:self.transientStateClass];
        _descriptionPool = [[iTermMetalBufferPool alloc] initWithDevice:device
                                                             bufferSize:sizeof(iTermCursorDescription)];
    }
    return self;
}

- (BOOL)rendererDisabled {
    return NO;
}

- (iTermMetalFrameDataStat)createTransientStateStat {
    return iTermMetalFrameDataStatPqCreateCursorTS;
}

- (Class)transientStateClass {
    return [iTermCursorRendererTransientState class];
}

- (instancetype)initWithDevice:(id<MTLDevice>)device {
    return [self initWithDevice:device
             vertexFunctionName:@"iTermCursorVertexShader"
           fragmentFunctionName:@"iTermCursorFragmentShader"];
}

- (nullable __kindof iTermMetalRendererTransientState *)createTransientStateForCellConfiguration:(iTermCellRenderConfiguration *)configuration
                                                                                   commandBuffer:(id<MTLCommandBuffer>)commandBuffer {
    __kindof iTermMetalRendererTransientState * _Nonnull transientState =
        [_cellRenderer createTransientStateForCellConfiguration:configuration
                                              commandBuffer:commandBuffer];
    [self initializeTransientState:transientState];
    return transientState;
}

- (void)initializeTransientState:(iTermCursorRendererTransientState *)tState {
}

- (iTermCursorDescription)cursorDescriptionWithTransientState:(iTermCursorRendererTransientState *)tState {
    const CGPoint origin = iTermCursorOriginForCellConfiguration(tState.cellConfiguration,
                                                                 tState.coord,
                                                                 tState.pixelOffset,
                                                                 tState.cursorHeight);
    // Convert color to the target color space before extracting components.
    // This ensures the filled cursor matches the frame cursor, which goes through
    // AppKit's color space conversion when drawing into an NSImage.
    NSColor *color = [tState.color colorUsingColorSpace:tState.configuration.colorSpace];
    iTermCursorDescription description = {
        .origin = {
            origin.x,
            origin.y
        },
        .color = {
            color.redComponent,
            color.greenComponent,
            color.blueComponent,
            1
        }
    };
    if (tState.useHDRCursor) {
        // Invariant: the glue (iTermMetalPerFrameState) forces cursorColor to white
        // wherever it sets useHDRWhite, so `color` is white here and we overwrite it
        // with the boosted maxValue white. We deliberately do not gate on a white
        // check: color-space conversion nudges the components off exactly 1.0, and
        // an exact check previously suppressed the glow entirely. Log (without
        // changing output) if a future path sets useHDRCursor without forcing white
        // so the split-across-two-files invariant is diagnosable in the field.
        if (color.redComponent < 0.9 || color.greenComponent < 0.9 || color.blueComponent < 0.9) {
            DLog(@"HDR cursor override with non-white color (%@, %@, %@); glue should have forced white",
                 @(color.redComponent), @(color.greenComponent), @(color.blueComponent));
        }
        // Use the shared clamp so the GPU and legacy renderers request the same
        // peak brightness regardless of the display's potential headroom.
        const CGFloat maxValue = [iTermCursor hdrCursorComponentValueForRequestedBrightness:tState.hdrBrightness
                                                                                    headroom:tState.configuration.maximumExtendedDynamicRangeColorComponentValue];
        description.color = simd_make_float4(maxValue, maxValue, maxValue, 1);
    }
    return description;
}

// Apply the smooth-blink fade to a cursor description's color, respecting the
// renderer's blend mode. compositeSourceOver expects premultiplied alpha
// (sourceRGBBlendFactor == One) so the rgb is scaled too; the default straight
// alpha blend only needs the alpha component scaled.
- (void)applyFadeOfTransientState:(iTermCursorRendererTransientState *)tState
                    toDescription:(iTermCursorDescription *)description {
    const CGFloat fadeAlpha = tState.fadeAlpha;
    if (fadeAlpha >= 1.0) {
        return;
    }
    if (tState.fadeOverBackground && tState.fadeBackground) {
        // Drawn opaque in the cursor's color (which may be an HDR white above 1) mixed over the
        // cell's background. The background is in the configuration's color space, like the
        // description's color.
        NSColor *background = [tState.fadeBackground colorUsingColorSpace:tState.configuration.colorSpace] ?: tState.fadeBackground;
        const CGFloat fill[4] = { description->color.x, description->color.y, description->color.z, 1 };
        const CGFloat backgroundComponents[4] = {
            background.redComponent, background.greenComponent, background.blueComponent, background.alphaComponent
        };
        CGFloat mixed[4];
        [iTermKittyCursorLayering sourceOverFill:fill alpha:fadeAlpha background:backgroundComponents result:mixed];
        description->color = simd_make_float4(mixed[0], mixed[1], mixed[2], 1);
        return;
    }
    const float a = MAX(0.0, MIN(1.0, (float)fadeAlpha));
    if ([[self class] blending].sourceRGBBlendFactor == MTLBlendFactorOne) {
        description->color *= simd_make_float4(a, a, a, a);
    } else {
        description->color.w *= a;
    }
}

// The size of the quad this renderer draws. A box cursor fills its cell.
- (CGSize)quadSizeWithTransientState:(iTermCursorRendererTransientState *)tState {
    return iTermBlockCursorFrame(tState.cellConfiguration, tState.coord, tState.effectiveWidthInCells, tState.pixelOffset).size;
}

- (CGRect)viewportFrameWithTransientState:(iTermCursorRendererTransientState *)tState {
    // The vertex shaders put the quad at the description's origin plus the margins in the
    // offset buffer (the left margin and the margin below the grid).
    const iTermCursorDescription description = [self cursorDescriptionWithTransientState:tState];
    const CGSize size = [self quadSizeWithTransientState:tState];
    const NSEdgeInsets margins = tState.margins;
    return CGRectMake(description.origin.x + margins.left,
                      description.origin.y + margins.top,
                      size.width,
                      size.height);
}

- (void)drawWithFrameData:(iTermMetalFrameData *)frameData
           transientState:(__kindof iTermMetalRendererTransientState *)transientState {
    iTermCursorRendererTransientState *tState = transientState;
    iTermCursorDescription description = [self cursorDescriptionWithTransientState:tState];
    [self applyFadeOfTransientState:tState toDescription:&description];
    id<MTLBuffer> descriptionBuffer = [_descriptionPool requestBufferFromContext:tState.poolContext
                                                                       withBytes:&description
                                                                  checkIfChanged:YES];
    [_cellRenderer drawWithTransientState:tState
                            renderEncoder:frameData.renderEncoder
                         numberOfVertices:6
                             numberOfPIUs:0
                            vertexBuffers:@{ @(iTermVertexInputIndexVertices): tState.vertexBuffer,
                                             @(iTermVertexInputIndexCursorDescription): descriptionBuffer,
                                             @(iTermVertexInputIndexOffset): tState.offsetBuffer }
                          fragmentBuffers:@{}
                                 textures:@{ } ];
}

@end

@implementation iTermUnderlineCursorRenderer

+ (iTermMetalBlending *)blending {
    // Composite-source-over so a partial fadeAlpha (smooth blink) does not punch a
    // hole in the destination alpha. The default straight-alpha blend uses
    // OneMinusSourceAlpha on the alpha channel, which drops the target's opacity
    // mid-fade and lets the backing bleed through in light mode. See the note on
    // iTermBlockCursorRenderer.
    return [iTermMetalBlending compositeSourceOver];
}

- (void)initializeTransientState:(iTermCursorRendererTransientState *)tState {
    [super initializeTransientState:tState];
}

- (void)drawWithFrameData:(iTermMetalFrameData *)frameData transientState:(__kindof iTermMetalCellRendererTransientState *)transientState {
    iTermCursorRendererTransientState *tState = transientState;
    tState.vertexBuffer = [_cellRenderer newQuadOfSize:CGSizeMake(tState.cellConfiguration.cellSize.width * tState.effectiveWidthInCells,
                                                                  [self underlineCursorHeight] * tState.cellConfiguration.scale)
                                           poolContext:tState.poolContext];
    [super drawWithFrameData:frameData transientState:transientState];
}

- (CGFloat)underlineCursorHeight {
    return [iTermAdvancedSettingsModel underlineCursorHeight];
}

- (CGSize)quadSizeWithTransientState:(iTermCursorRendererTransientState *)tState {
    return CGSizeMake(tState.cellConfiguration.cellSize.width * tState.effectiveWidthInCells,
                      [self underlineCursorHeight] * tState.cellConfiguration.scale);
}

@end

@implementation iTermHorizontalShadowCursorRenderer

+ (iTermMetalBlending *)blending {
    return [iTermMetalBlending compositeSourceOver];
}

- (CGFloat)underlineCursorHeight {
    return 1;
}

- (iTermCursorDescription)cursorDescriptionWithTransientState:(iTermCursorRendererTransientState *)tState {
    iTermCursorDescription description = [super cursorDescriptionWithTransientState:tState];
    if (tState.color.isDark) {
        description.color = simd_make_float4(0.5, 0.5, 0.5, 0.5);
    } else {
        description.color = simd_make_float4(0, 0, 0, 0.5);
    }
    description.origin.y += [super underlineCursorHeight] * tState.cellConfiguration.scale;
    return description;
}

@end

@implementation iTermBarCursorRenderer

+ (iTermMetalBlending *)blending {
    // Preserve the destination alpha while fading. See the note on
    // iTermBlockCursorRenderer.
    return [iTermMetalBlending compositeSourceOver];
}

- (void)initializeTransientState:(iTermCursorRendererTransientState *)tState {
    [super initializeTransientState:tState];
    const CGFloat width = [self barCursorWidth];

    CGFloat height;
    if ([iTermAdvancedSettingsModel fullHeightCursor]) {
        height = MAX(tState.cellConfiguration.cellSize.height, tState.cellConfiguration.cellSizeWithoutSpacing.height);
    } else {
        height = MIN(tState.cellConfiguration.cellSize.height, tState.cellConfiguration.cellSizeWithoutSpacing.height);
    }
    tState.vertexBuffer =
        [_cellRenderer newQuadOfSize:CGSizeMake(tState.configuration.scale * width,
                                                height)
                         poolContext:tState.poolContext];
}

- (CGFloat)barCursorWidth {
    return [iTermAdvancedSettingsModel verticalBarCursorWidth];
}

- (CGSize)quadSizeWithTransientState:(iTermCursorRendererTransientState *)tState {
    return CGSizeMake(tState.configuration.scale * [self barCursorWidth],
                      iTermCursorHeightForCellConfiguration(tState.cellConfiguration));
}

@end

@implementation iTermVerticalShadowCursorRenderer

+ (iTermMetalBlending *)blending {
    return [iTermMetalBlending compositeSourceOver];
}

- (CGFloat)barCursorWidth {
    return 1;
}

- (iTermCursorDescription)cursorDescriptionWithTransientState:(iTermCursorRendererTransientState *)tState {
    iTermCursorDescription description = [super cursorDescriptionWithTransientState:tState];
    if (tState.color.isDark) {
        description.color = simd_make_float4(0.5, 0.5, 0.5, 0.5);
    } else {
        description.color = simd_make_float4(0, 0, 0, 0.5);
    }
    // This class overrides -barCursorWidth to 1, the shadow's own width; [super barCursorWidth]
    // is the bar's configured width, so the shadow starts just right of the bar.
    description.origin.x += [super barCursorWidth] * tState.cellConfiguration.scale;
    return description;
}

@end

@implementation iTermIMECursorRenderer

- (CGFloat)barCursorWidth {
    return 2;
}

@end

static id<MTLBuffer> iTermNewVertexBufferWithBlockCursorQuad(iTermCursorRendererTransientState *tState,
                                                             iTermMetalCellRenderer *cellRenderer) {
    const CGRect frame = iTermBlockCursorFrame(tState.cellConfiguration,
                                               tState.coord,
                                               tState.effectiveWidthInCells,
                                               tState.pixelOffset);
    return [cellRenderer newQuadWithFrame:CGRectMake(0,
                                                     0,
                                                     frame.size.width,
                                                     frame.size.height)
                             textureFrame:CGRectMake(0, 0, 1, 1)
                              poolContext:tState.poolContext];
}


@implementation iTermBlockCursorRenderer

// Composite-source-over instead of the default straight-alpha blend. The default
// blend's alpha channel uses (srcAlpha=SourceAlpha, dstAlpha=OneMinusSourceAlpha),
// so filling the cell at a partial fadeAlpha (smooth blink) reduces the render
// target's alpha to 1 - fade + fade^2 (min 0.75 at fade=0.5). That partial hole
// lets a light backing show through mid-fade, so a fading black box appears to pass
// through light gray in light mode instead of going straight to the background
// color. compositeSourceOver keeps alpha at max(src, dst) = 1 while producing the
// identical RGB result (applyFadeAlpha premultiplies the color for this blend mode),
// so the fill stays opaque throughout the fade. Issue 12990.
+ (iTermMetalBlending *)blending {
    return [iTermMetalBlending compositeSourceOver];
}

- (void)initializeTransientState:(iTermCursorRendererTransientState *)tState {
    [super initializeTransientState:tState];
}

- (void)drawWithFrameData:(iTermMetalFrameData *)frameData transientState:(__kindof iTermMetalCellRendererTransientState *)transientState {
    iTermCursorRendererTransientState *tState = transientState;
    tState.vertexBuffer = iTermNewVertexBufferWithBlockCursorQuad(tState, _cellRenderer);
    [super drawWithFrameData:frameData transientState:transientState];
}

@end

@implementation iTermFrameCursorRenderer {
    id<MTLTexture> _texture;
    CGSize _textureSize;
}

- (Class)transientStateClass {
    return [iTermFrameCursorRendererTransientState class];
}

- (void)initializeTransientState:(iTermFrameCursorRendererTransientState *)tState {
    [super initializeTransientState:tState];
    tState.renderer = self;
}

- (void)drawWithFrameData:(iTermMetalFrameData *)frameData
           transientState:(__kindof iTermMetalCellRendererTransientState *)transientState {
    iTermFrameCursorRendererTransientState *tState = transientState;
    [tState updateTexture];
    tState.vertexBuffer = iTermNewVertexBufferWithBlockCursorQuad(tState, _cellRenderer);
    iTermCursorDescription description = [self cursorDescriptionWithTransientState:tState];
    [self applyFadeOfTransientState:tState toDescription:&description];
    id<MTLBuffer> descriptionBuffer = [_descriptionPool requestBufferFromContext:tState.poolContext
                                                                       withBytes:&description
                                                                  checkIfChanged:YES];
    [_cellRenderer drawWithTransientState:tState
                            renderEncoder:frameData.renderEncoder
                         numberOfVertices:6
                             numberOfPIUs:0
                            vertexBuffers:@{ @(iTermVertexInputIndexVertices): tState.vertexBuffer,
                                             @(iTermVertexInputIndexCursorDescription): descriptionBuffer,
                                             @(iTermVertexInputIndexOffset): tState.offsetBuffer }
                          fragmentBuffers:@{}
                                 textures:@{ @(iTermTextureIndexPrimary): tState.texture } ];
}

@end

@implementation iTermCopyModeCursorRenderer {
    id<MTLTexture> _texture;
    CGSize _textureSize;
}

- (Class)transientStateClass {
    return [iTermCopyModeCursorRendererTransientState class];
}

- (void)initializeTransientState:(iTermCopyModeCursorRendererTransientState *)tState {
    [super initializeTransientState:tState];
    tState.renderer = self;
    tState.vertexBuffer = [_cellRenderer newQuadOfSize:CGSizeMake(tState.cellConfiguration.cellSize.width,
                                                                  tState.cellConfiguration.cellSize.height)
                                           poolContext:tState.poolContext];
}

- (void)drawWithFrameData:(iTermMetalFrameData *)frameData
           transientState:(__kindof iTermMetalCellRendererTransientState *)transientState {
    iTermCopyModeCursorRendererTransientState *tState = transientState;
    iTermCursorDescription description = {
        .origin = {
            tState.cellConfiguration.cellSize.width * tState.coord.x - tState.size.width / 2 + tState.pixelOffset.x,
            tState.cellConfiguration.cellSize.height * (tState.cellConfiguration.gridSize.height - tState.coord.y - 1),
        },
        .color = { 0, 0, 0, 0 }
    };
    // This cursor is a little larger than a cell.
    tState.vertexBuffer = [_cellRenderer newQuadOfSize:CGSizeMake(tState.size.width,
                                                                  tState.size.height)
                                           poolContext:tState.poolContext];
    id<MTLBuffer> descriptionBuffer = [_descriptionPool requestBufferFromContext:tState.poolContext
                                                                       withBytes:&description
                                                                  checkIfChanged:YES];
    [_cellRenderer drawWithTransientState:tState
                            renderEncoder:frameData.renderEncoder
                         numberOfVertices:6
                             numberOfPIUs:0
                            vertexBuffers:@{ @(iTermVertexInputIndexVertices): tState.vertexBuffer,
                                             @(iTermVertexInputIndexCursorDescription): descriptionBuffer,
                                             @(iTermVertexInputIndexOffset): tState.offsetBuffer }
                          fragmentBuffers:@{}
                                 textures:@{ @(iTermTextureIndexPrimary): tState.texture } ];
}

@end

@implementation iTermKeyCursorRenderer {
    id<MTLTexture> _lightTexture;
    id<MTLTexture> _darkTexture;
    CGSize _textureSize;
}

- (Class)transientStateClass {
    return [iTermKeyCursorRendererTransientState class];
}

- (void)initializeTransientState:(iTermKeyCursorRendererTransientState *)tState {
    [super initializeTransientState:tState];
    tState.vertexBuffer = [_cellRenderer newQuadOfSize:CGSizeMake(tState.cellConfiguration.cellSize.width,
                                                                  tState.cellConfiguration.cellSize.height)
                                           poolContext:tState.poolContext];
}

- (void)drawWithFrameData:(iTermMetalFrameData *)frameData
           transientState:(__kindof iTermMetalCellRendererTransientState *)transientState {
    iTermCopyModeCursorRendererTransientState *tState = transientState;
    iTermCursorDescription description = {
        .origin = {
            tState.cellConfiguration.cellSize.width * tState.coord.x + tState.pixelOffset.x,
            tState.cellConfiguration.cellSize.height * (tState.cellConfiguration.gridSize.height - tState.coord.y - 1),
        },
        .color = { 1, 1, 1, 1 }
    };
    id<MTLBuffer> descriptionBuffer = [_descriptionPool requestBufferFromContext:tState.poolContext
                                                                       withBytes:&description
                                                                  checkIfChanged:YES];
    ITAssertWithMessage(descriptionBuffer != nil, @"Nil description buffer of size %@", @(_descriptionPool.bufferSize));
    ITAssertWithMessage(tState.vertexBuffer != nil, @"Nil vertex buffer");
    ITAssertWithMessage(tState.offsetBuffer != nil, @"Nil offset buffer");

    if (!_lightTexture ||
        ![NSObject object:self.colorSpace isEqualToObject:tState.configuration.colorSpace] ||
        !CGSizeEqualToSize(_textureSize, tState.cellConfiguration.cellSize)) {
        _lightTexture = [self.cellRenderer textureFromImage:[iTermImageWrapper withImage:[[[[NSBundle bundleForClass:self.class] imageForResource:@"key-light"] it_imageOfSize:tState.cellConfiguration.cellSize] it_verticallyFlippedImage]]
                                               context:nil
                                            colorSpace:tState.configuration.colorSpace];
        _darkTexture = [self.cellRenderer textureFromImage:[iTermImageWrapper withImage:[[[[NSBundle bundleForClass:self.class] imageForResource:@"key-dark"] it_imageOfSize:tState.cellConfiguration.cellSize] it_verticallyFlippedImage]]
                                               context:nil
                                            colorSpace:tState.configuration.colorSpace];
        if (!_lightTexture || !_darkTexture) {
            static dispatch_once_t onceToken;
            dispatch_once(&onceToken, ^{
                dispatch_async(dispatch_get_main_queue(), ^{
                    [iTermAppSignatureValidator warnWithReason:@"While loading the key cursor image"];
                });
            });
            return;
        }
        self.colorSpace = tState.configuration.colorSpace;
        _textureSize = tState.cellConfiguration.cellSize;
    }
    [_cellRenderer drawWithTransientState:tState
                            renderEncoder:frameData.renderEncoder
                         numberOfVertices:6
                             numberOfPIUs:0
                            vertexBuffers:@{ @(iTermVertexInputIndexVertices): tState.vertexBuffer,
                                             @(iTermVertexInputIndexCursorDescription): descriptionBuffer,
                                             @(iTermVertexInputIndexOffset): tState.offsetBuffer }
                          fragmentBuffers:@{}
                                 textures:@{ @(iTermTextureIndexPrimary): tState.backgroundIsDark ? _lightTexture : _darkTexture } ];
}

@end

NS_ASSUME_NONNULL_END
