@import simd;
@import MetalKit;

#import "iTermMetalDriver.h"

#import "DebugLogging.h"
#import "FutureMethods.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermCursor.h"
#import "iTermASCIITexture.h"
#import "iTermAlphaBlendingHelper.h"
#import "iTermBackgroundImageRenderer.h"
#import "iTermBackgroundColorRenderer.h"
#import "iTermBadgeRenderer.h"
#import "iTermBroadcastStripesRenderer.h"
#import "iTermCopyBackgroundRenderer.h"
#import "iTermCursorGuideRenderer.h"
#import "iTermCursorRenderer.h"
#import "iTermFullScreenFlashRenderer.h"
#import "iTermHighlightRowRenderer.h"
#import "iTermHistogram.h"
#import "iTermImageRenderer.h"
#import "iTermIndicatorRenderer.h"
#import "iTermLineStyleMarkRenderer.h"
#import "iTermMetalDebugInfo.h"
#import "iTermMetalFrameData.h"
#import "iTermMetalRenderer.h"
#import "iTermMarkRenderer.h"
#import "iTermMetalRowData.h"
#import "iTermOffscreenCommandLineBackgroundRenderer.h"
#import "iTermPreciseTimer.h"
#import "iTermPreferences.h"
#import "iTermTextDrawingHelper.h"
#import "iTermTextRendererTransientState.h"
#import "iTermTexture.h"
#import "iTermTimestampsRenderer.h"
#import "iTermShaderTypes.h"
#import "iTermTextRenderer.h"
#import "iTermTextureArray.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSMutableData+iTerm.h"
#import "PTYTextView.h"
#import <stdatomic.h>

@interface iTermMetalDriverAsyncContext : NSObject
@property (nonatomic, strong) dispatch_group_t group;
@property (nonatomic) BOOL aborted;
@property (nonatomic) int count;
@end

@implementation iTermMetalDriverAsyncContext
@end


@implementation iTermMetalCursorInfo {
    vector_float4 _normalTextColors[iTermBoxCursorMaxColumns];
    vector_float4 _normalBackgroundColors[iTermBoxCursorMaxColumns];
}

- (const vector_float4 *)normalTextColors {
    return _normalTextColors;
}

- (const vector_float4 *)normalBackgroundColors {
    return _normalBackgroundColors;
}

- (void)recordNormalBackgroundColor:(vector_float4)color forColumn:(int)x {
    const int i = x - _normalTextColorsFirstColumn;
    if (i < 0 || i >= _normalTextColorsCount) {
        return;
    }
    _normalBackgroundColors[i] = color;
}

- (void)recordNormalTextColor:(vector_float4)color forColumn:(int)x {
    if (_normalTextColorsCount == 0) {
        _normalTextColorsFirstColumn = x;
    }
    if (_normalTextColorsCount >= iTermBoxCursorMaxColumns ||
        x != _normalTextColorsFirstColumn + _normalTextColorsCount) {
        ITConservativeBetaAssert(NO, @"Unexpected column %d after %d columns starting at %d",
                     x, _normalTextColorsCount, _normalTextColorsFirstColumn);
        return;
    }
    _normalTextColors[_normalTextColorsCount++] = color;
}

- (void)setColumnGeometry:(iTermColumnGeometry *)columnGeometry
                     line:(const screen_char_t *)line
                    width:(int)width {
    if (!columnGeometry) {
        _columnBox = nil;
        return;
    }
    _columnBox = [[iTermNaturalWidthCursorBox alloc] initWithGeometry:columnGeometry
                                                               column:_coord.x
                                                                count:_doubleWidth ? 2 : 1
                                                                 line:line
                                                                width:width];
}

- (CGFloat)columnShift {
    return _columnBox ? _columnBox.columnShift : 0;
}

- (CGPoint)drawingPixelOffset {
    return CGPointMake(_pixelOffset.x + self.columnShift * _scale, _pixelOffset.y);
}

- (CGFloat)columnLeftShift {
    return _columnBox ? _columnBox.columnLeftShift : 0;
}

- (CGPoint)columnPixelOffset {
    return CGPointMake(_pixelOffset.x + self.columnLeftShift * _scale, _pixelOffset.y);
}

- (CGPoint)copyModeDrawingPixelOffset {
    return CGPointMake(_copyModeColumnShift * _scale, 0);
}

- (CGFloat)widthInCells {
    if (_columnBox) {
        return _columnBox.widthInCells;
    }
    return _doubleWidth ? 2 : 1;
}

- (void)enumerateBoxCoverageInRowOfWidth:(int)width
                                   block:(void (^ NS_NOESCAPE)(int x, CGFloat coverage))block {
    if (_columnBox) {
        [_columnBox enumerateCoverageWithColumnOffset:_columnOffset
                                                width:width
                                           maxColumns:iTermBoxCursorMaxColumns
                                                block:^(int32_t x, CGFloat coverage) {
            block(x, coverage);
        }];
        return;
    }
    const CGFloat boxLeft = _coord.x + _columnOffset;
    const CGFloat boxRight = boxLeft + (_doubleWidth ? 2 : 1);
    const int firstColumn = MAX(0, (int)floor(boxLeft));
    const int lastColumn = MIN(width - 1, (int)ceil(boxRight) - 1);
    for (int x = firstColumn; x <= lastColumn; x++) {
        const CGFloat coverage = MIN(1, MAX(0, MIN(boxRight, x + 1) - MAX(boxLeft, x)));
        if (coverage <= 0.001) {
            continue;
        }
        block(x, coverage);
    }
}

@end

@implementation iTermMetalIMEInfo

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p cursor=%@ range=%@>",
            NSStringFromClass(self.class),
            self,
            VT100GridCoordDescription(_cursorCoord),
            VT100GridCoordRangeDescription(_markedRange)];
}

- (void)setRangeStart:(VT100GridCoord)start {
    _markedRange.start = start;
}

- (void)setRangeEnd:(VT100GridCoord)end {
    _markedRange.end = end;
}

@end

typedef struct {
    // The current size of our view so we can use this in our render pipeline
    vector_uint2 viewportSize;
    CGSize cellSize;
    CGSize cellSizeWithoutSpacing;
    int rows;
    int columns;
    CGFloat scale;
    CGSize glyphSize;
    CGSize asciiOffset;
    CGContextRef context;
#if ENABLE_UNFAMILIAR_TEXTURE_WORKAROUND
    NSInteger unfamiliarTextureCount;
#endif
    CGFloat maximumExtendedDynamicRangeColorComponentValue;
    CGFloat legacyScrollbarWidth;
    CGFloat rightExtraPixels;
    CGFloat panelReservationPixels;
    BOOL extendBackgroundColorIntoMargins;
} iTermMetalDriverMainThreadState;

// Number of iTermMetalDriver instances not yet deallocated. Logged on every change so the retrospective
// debug log shows whether drivers removed from their views are being kept alive (issue 13284).
static _Atomic int gLiveMetalDriverCount;

// Serialize slow command queue releases across tabs without blocking the rendering queue.
static dispatch_queue_t iTermMetalDriverReleaseQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_queue_attr_t attr =
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        queue = dispatch_queue_create("com.iterm2.metal-driver-release", attr);
    });
    return queue;
}

@interface iTermMetalDriver()

// When less than infinity, we need to trigger our own redraw. This could be because we failed to
// get a frame or there are too many concurrent draws. When the current attempt at drawing finishes
// a call to setNeedsDisplay: will be made after this duration. It is reset to INFINITY when a draw
// is not needed.
@property (atomic) NSTimeInterval needsDrawAfterDuration;
@property (atomic) BOOL waitingOnSynchronousDraw;
@property (nonatomic, readonly) iTermMetalDriverMainThreadState *mainThreadState;
@end

@implementation iTermMetalDriver {
    MTLPixelFormat _framebufferPixelFormat;
    iTermMarginRenderer *_marginRenderer;
    iTermBackgroundImageRenderer *_backgroundImageRenderer;
    iTermBackgroundColorRenderer *_backgroundColorRenderer;
    iTermOffscreenCommandLineBackgroundRenderer *_offscreenCommandLineBackgroundRenderer;
    iTermTextRenderer *_textRenderer;
    iTermOffscreenCommandLineTextRenderer *_offscreenCommandLineTextRenderer;
    iTermOffscreenCommandLineBackgroundColorRenderer *_offscreenCommandLineBackgroundColorRenderer;
    iTermMarkRenderer *_arrowStyleMarkRenderer;
    iTermLineStyleMarkRenderer *_lineStyleMarkRenderer;
    iTermBadgeRenderer *_badgeRenderer;
    iTermFullScreenFlashRenderer *_flashRenderer;
    iTermTimestampsRenderer *_timestampsRenderer;
    iTermIndicatorRenderer *_indicatorRenderer;
    iTermBroadcastStripesRenderer *_broadcastStripesRenderer;
    iTermCursorGuideRenderer *_cursorGuideRenderer;
    iTermHighlightRowRenderer *_highlightRowRenderer;
    iTermCursorRenderer *_horizontalShadowCursorRenderer;
    iTermCursorRenderer *_verticalShadowCursorRenderer;
    iTermCursorRenderer *_underlineCursorRenderer;
    iTermCursorRenderer *_barCursorRenderer;
    iTermCursorRenderer *_imeCursorRenderer;
    iTermCursorRenderer *_blockCursorRenderer;
    iTermCursorRenderer *_frameCursorRenderer;
    iTermCopyModeCursorRenderer *_copyModeCursorRenderer;
    iTermCopyBackgroundRenderer *_copyBackgroundRenderer;
    iTermCursorRenderer *_keyCursorRenderer;
    iTermImageRenderer *_imageRenderer;
    iTermCopyToDrawableRenderer *_copyToDrawableRenderer;
    iTermBlockRenderer *_blockRenderer;
    iTermPillBackgroundRenderer *_pillBackgroundRenderer;
    iTermTerminalButtonRenderer *_terminalButtonRenderer;
    iTermRectangleRenderer *_rectangleRenderer;
    iTermUnderlineRenderer *_underlineRenderer;
    iTermUnderlineCompositeRenderer *_underlineCompositeRenderer;
    iTermKittyImageRenderer *_kittyImageRenderer;

    // This one is special because it's debug only
    iTermCopyOffscreenRenderer *_copyOffscreenRenderer;
    iTermTexturePool *_fullSizeTexturePool;

    // Written on _queue in didComplete:, read on main thread after dispatch_group_wait.
    id<MTLTexture> _capturedTexture;
    BOOL _captureNextFrame;

    // The command Queue from which we'll obtain command buffers
    id<MTLCommandQueue> _commandQueue;

    // Resources bound by the most recently committed frame. Guarded by @synchronized(self).
    // Written on the private queue, read on the main thread by -keepResourcesWarmInMetalView:.
    NSArray<id<MTLResource>> *_keepWarmResources;
    // A 1x1 render target for keep-warm passes. Main thread only.
    id<MTLTexture> _keepWarmTexture;
    iTermMetalDriverMainThreadState _mainThreadState;

#if ENABLE_PRIVATE_QUEUE
    dispatch_queue_t _queue;
#endif
    iTermPreciseTimerStats _stats[iTermMetalFrameDataStatCount];
#if ENABLE_STATS
    NSArray<iTermHistogram *> *_statHistograms;
#endif
    int _dropped;
    int _total;

    // Private queue access only
    BOOL _expireNonASCIIGlyphs;

    // @synchronized(self)
    NSMutableArray *_currentFrames;
    NSTimeInterval _startTime;
    MovingAverage *_fpsMovingAverage;
    NSTimeInterval _lastFrameTime;
    NSTimeInterval _lastFrameStartTime;
    iTermHistogram *_startToStartHistogram;
    iTermHistogram *_inFlightHistogram;
    iTermHistogram *_currentDrawableTimeHistogram;
    MovingAverage *_currentDrawableTime;
    NSInteger _maxFramesInFlight;

    // For client-driven calls through drawAsynchronouslyInView, this will
    // be nonnil and holds the state needed by those calls. Will bet set to nil if the frame will
    // be drawn by reallyDrawInMTKView:.
    iTermMetalDriverAsyncContext *_context;
#if ENABLE_UNFAMILIAR_TEXTURE_WORKAROUND
    // Used to work around a bug where presentDrawable: sometimes doesn't work. It only seems to
    // happen with a never-before-seen texture. Holds weak refs to drawables' textures.
    NSPointerArray *_familiarTextures;
#endif
}

- (nullable instancetype)initWithDevice:(nonnull id<MTLDevice>)device
                 framebufferPixelFormat:(MTLPixelFormat)framebufferPixelFormat {
    self = [super init];
    if (self) {
        _framebufferPixelFormat = framebufferPixelFormat;
        static int gNextIdentifier;
        _identifier = [NSString stringWithFormat:@"[driver %d]", gNextIdentifier++];
        _startToStartHistogram = [[iTermHistogram alloc] init];
        _inFlightHistogram = [[iTermHistogram alloc] init];
        _inFlightHistogram.discrete = YES;
        _currentDrawableTimeHistogram = [[iTermHistogram alloc] init];
        _startTime = [NSDate timeIntervalSinceReferenceDate];
        _fullSizeTexturePool = [[iTermTexturePool alloc] init];
        
        _marginRenderer = [[iTermMarginRenderer alloc] initWithDevice:device];
        _backgroundImageRenderer = [[iTermBackgroundImageRenderer alloc] initWithDevice:device];
        _textRenderer = [[iTermTextRenderer alloc] initWithDevice:device];
        _offscreenCommandLineTextRenderer = [[iTermOffscreenCommandLineTextRenderer alloc] initWithDevice:device];
        _offscreenCommandLineBackgroundColorRenderer = [[iTermOffscreenCommandLineBackgroundColorRenderer alloc] initWithDevice:device];
        _backgroundColorRenderer = [[iTermBackgroundColorRenderer alloc] initWithDevice:device];
        _offscreenCommandLineBackgroundRenderer = [[iTermOffscreenCommandLineBackgroundRenderer alloc] initWithDevice:device];
        _arrowStyleMarkRenderer = [[iTermMarkRenderer alloc] initWithDevice:device];
        _lineStyleMarkRenderer = [[iTermLineStyleMarkRenderer alloc] initWithDevice:device];
        _badgeRenderer = [[iTermBadgeRenderer alloc] initWithDevice:device];
        _flashRenderer = [[iTermFullScreenFlashRenderer alloc] initWithDevice:device];
        _timestampsRenderer = [[iTermTimestampsRenderer alloc] initWithDevice:device];
        _indicatorRenderer = [[iTermIndicatorRenderer alloc] initWithDevice:device];
        _broadcastStripesRenderer = [[iTermBroadcastStripesRenderer alloc] initWithDevice:device];
        _cursorGuideRenderer = [[iTermCursorGuideRenderer alloc] initWithDevice:device];
        _highlightRowRenderer = [[iTermHighlightRowRenderer alloc] initWithDevice:device];
        _imageRenderer = [[iTermImageRenderer alloc] initWithDevice:device];
        _horizontalShadowCursorRenderer = [iTermCursorRenderer newHorizontalShadowCursorRendererWithDevice:device];
        _verticalShadowCursorRenderer = [iTermCursorRenderer newVerticalShadowCursorRendererWithDevice:device];
        _underlineCursorRenderer = [iTermCursorRenderer newUnderlineCursorRendererWithDevice:device];
        _barCursorRenderer = [iTermCursorRenderer newBarCursorRendererWithDevice:device];
        _imeCursorRenderer = [iTermCursorRenderer newIMECursorRendererWithDevice:device];
        _blockCursorRenderer = [iTermCursorRenderer newBlockCursorRendererWithDevice:device];
        _frameCursorRenderer = [iTermCursorRenderer newFrameCursorRendererWithDevice:device];
        _copyModeCursorRenderer = [iTermCursorRenderer newCopyModeCursorRendererWithDevice:device];
        _keyCursorRenderer = [iTermCursorRenderer newKeyCursorRendererWithDevice:device];
        _copyBackgroundRenderer = [[iTermCopyBackgroundRenderer alloc] initWithDevice:device];
        _copyToDrawableRenderer = [[iTermCopyToDrawableRenderer alloc] initWithDevice:device];
        _blockRenderer = [[iTermBlockRenderer alloc] initWithDevice:device];
        _pillBackgroundRenderer = [[iTermPillBackgroundRenderer alloc] initWithDevice:device];
        _terminalButtonRenderer = [[iTermTerminalButtonRenderer alloc] initWithDevice:device];
        _rectangleRenderer = [[iTermRectangleRenderer alloc] initWithDevice:device];
        _underlineRenderer = [[iTermUnderlineRenderer alloc] initWithDevice:device];
        _underlineCompositeRenderer = [[iTermUnderlineCompositeRenderer alloc] initWithDevice:device];
        _kittyImageRenderer = [[iTermKittyImageRenderer alloc] initWithDevice:device];

        if ([iTermAdvancedSettingsModel metalSharedCommandQueue]) {
            _commandQueue = [iTermMetalCommandQueueProvider commandQueueForDevice:device];
        } else {
            _commandQueue = [device newCommandQueue];
        }
        const int liveDrivers = atomic_fetch_add_explicit(&gLiveMetalDriverCount, 1, memory_order_relaxed) + 1;
        RLog(@"Created metal driver %@. %d are now alive.", _identifier, liveDrivers);
#if ENABLE_PRIVATE_QUEUE
        // TexturePageCollection, TexturePage, and iTermTexturePageCollectionSharedPointer are shared
        // among all sessions but are not thread-safe. For now move all metal drivers to a single
        // queue to serialize access to these data structures to avoid data races. Longer term I
        // think I should rewrite them in thread-safe Swift because they are nearly incomprehensible
        // in their current form.
        static dispatch_queue_t queue;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            queue = dispatch_queue_create("com.iterm2.metalDriver", NULL);;
        });
        _queue = queue;
#endif
#if ENABLE_UNFAMILIAR_TEXTURE_WORKAROUND
        _familiarTextures = [NSPointerArray weakObjectsPointerArray];
#endif

        _currentFrames = [NSMutableArray array];
        _currentDrawableTime = [[MovingAverage alloc] init];
        _currentDrawableTime.alpha = 0.75;

        _fpsMovingAverage = [[MovingAverage alloc] init];
        _fpsMovingAverage.alpha = 0.75;
#if ENABLE_STATS
        iTermMetalFrameDataStatsBundleInitialize(_stats);
        _statHistograms = [[NSArray sequenceWithRange:NSMakeRange(0, iTermMetalFrameDataStatCount)] mapWithBlock:^id(NSNumber *anObject) {
            return [[iTermHistogram alloc] init];
        }];
#endif
        _maxFramesInFlight = iTermMetalDriverMaximumNumberOfFramesInFlight;
        _needsDrawAfterDuration = INFINITY;

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidBecomeActive:)
                                                     name:NSApplicationDidBecomeActiveNotification
                                                   object:nil];
    }

    return self;
}

- (void)dealloc {
    const int liveDrivers = atomic_fetch_sub_explicit(&gLiveMetalDriverCount, 1, memory_order_relaxed) - 1;
    RLog(@"Deallocated metal driver %@. %d are still alive.", _identifier, liveDrivers);
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    // This reference to _mainThreadState is *possibly* unsafe! dealloc gets called off the main
    // queue. But there should not be any remaining references to mainThreadState once you get to
    // dealloc.
    CGContextRef context = _mainThreadState.context;
    dispatch_async(dispatch_get_main_queue(), ^{
        CGContextRelease(context);
    });

    // Destroying a command queue is slow, and deselecting a tab destroys its driver on the main thread.
    __block id<MTLCommandQueue> commandQueue = _commandQueue;
    _commandQueue = nil;
    dispatch_async(iTermMetalDriverReleaseQueue(), ^{
        commandQueue = nil;
    });
}

- (iTermMetalDriverMainThreadState *)mainThreadState {
    assert([NSThread isMainThread]);
    return &_mainThreadState;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
#if ENABLE_STATS
#if ENABLE_PRIVATE_QUEUE
    dispatch_async(_queue, ^{
        iTermMetalFrameDataStatsBundleInitialize(self->_stats);
        [self->_statHistograms enumerateObjectsUsingBlock:^(iTermHistogram * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            [obj clear];
        }];
    });
#else
    iTermMetalFrameDataStatsBundleInitialize(_stats);
#endif
#endif  // ENABLE_STATS
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p identifier=%@>", NSStringFromClass([self class]), self, _identifier];
}

#pragma mark - APIs

- (void)setCellSize:(CGSize)cellSize
cellSizeWithoutSpacing:(CGSize)cellSizeWithoutSpacing
          glyphSize:(CGSize)glyphSize
           gridSize:(VT100GridSize)gridSize
        asciiOffset:(CGSize)asciiOffset
              scale:(CGFloat)scale
            context:(CGContextRef)context
legacyScrollbarWidth:(unsigned int)legacyScrollbarWidth
   rightExtraPoints:(CGFloat)rightExtraPoints
panelReservationPoints:(CGFloat)panelReservationPoints {
    scale = MAX(1, scale);
    cellSize.width *= scale;
    cellSize.height *= scale;

    glyphSize.width *= scale;
    glyphSize.height *= scale;
    
    cellSizeWithoutSpacing.width *= scale;
    cellSizeWithoutSpacing.height *= scale;

    if (scale == 0) {
        DLog(@"Warning: scale is 0");
    }
    DLog(@"Cell size is now %@x%@, grid size is now %@x%@", @(cellSize.width), @(cellSize.height), @(gridSize.width), @(gridSize.height));
    if (self.mainThreadState->context) {
        CGContextRelease(self.mainThreadState->context);
        self.mainThreadState->context = NULL;
    }
    CGContextRetain(context);
    self.mainThreadState->cellSize = cellSize;
    self.mainThreadState->cellSizeWithoutSpacing = cellSizeWithoutSpacing;
    self.mainThreadState->rows = MAX(1, gridSize.height);
    self.mainThreadState->columns = MAX(1, gridSize.width);
    self.mainThreadState->scale = scale;
    self.mainThreadState->glyphSize = glyphSize;
    self.mainThreadState->asciiOffset = asciiOffset;
    self.mainThreadState->context = context;
    self.mainThreadState->legacyScrollbarWidth = legacyScrollbarWidth * scale;
    self.mainThreadState->rightExtraPixels = rightExtraPoints * scale;
    self.mainThreadState->panelReservationPixels = panelReservationPoints * scale;
    self.mainThreadState->extendBackgroundColorIntoMargins = [iTermAdvancedSettingsModel extendBackgroundColorIntoMargins];

}

#pragma mark - iTermMetalViewDelegate

// Main thread. Submits a command buffer that declares use of every resource the last frame bound
// but draws nothing, so macOS doesn't unwire them while idle. Returns NO if there is nothing to keep
// warm yet, in which case the caller should fall back to a real redraw.
- (BOOL)keepResourcesWarmInMetalView:(nonnull iTermMetalView *)view {
    NSArray<id<MTLResource>> *resources;
    @synchronized(self) {
        resources = _keepWarmResources;
    }
    if (resources.count == 0) {
        DLog(@"No resources to keep warm");
        return NO;
    }
    if (!_keepWarmTexture) {
        MTLTextureDescriptor *descriptor =
            [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                               width:1
                                                              height:1
                                                           mipmapped:NO];
        descriptor.usage = MTLTextureUsageRenderTarget;
        descriptor.storageMode = MTLStorageModePrivate;
        _keepWarmTexture = [_commandQueue.device newTextureWithDescriptor:descriptor];
        _keepWarmTexture.label = @"Keep-warm target";
        if (!_keepWarmTexture) {
            DLog(@"Failed to allocate keep-warm texture");
            return NO;
        }
    }
    MTLRenderPassDescriptor *passDescriptor = [MTLRenderPassDescriptor renderPassDescriptor];
    passDescriptor.colorAttachments[0].texture = _keepWarmTexture;
    passDescriptor.colorAttachments[0].loadAction = MTLLoadActionClear;
    passDescriptor.colorAttachments[0].storeAction = MTLStoreActionDontCare;

    id<MTLCommandBuffer> commandBuffer = [_commandQueue commandBuffer];
    commandBuffer.label = @"Keep resources warm";
    id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:passDescriptor];
    if (!encoder) {
        DLog(@"Failed to create keep-warm encoder");
        return NO;
    }
    encoder.label = @"Keep resources warm";
    for (id<MTLResource> resource in resources) {
        [encoder useResource:resource
                       usage:MTLResourceUsageRead
                      stages:MTLRenderStageVertex | MTLRenderStageFragment];
    }
    [encoder endEncoding];
    [commandBuffer commit];
    DLog(@"Kept %@ resources warm for %@", @(resources.count), view);
    return YES;
}

- (void)metalView:(nullable iTermMetalView *)view drawableSizeWillChange:(CGSize)size {
    self.mainThreadState->viewportSize.x = size.width;
    self.mainThreadState->viewportSize.y = size.height;
}

// Called whenever the view needs to render a frame
- (void)drawInMetalView:(nonnull iTermMetalView *)view {
    DLog(@"Draw metal");
    const NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    const NSTimeInterval dt = now - _lastFrameStartTime;
    _lastFrameStartTime = now;

    iTermMetalDriverAsyncContext *context = _context;
    BOOL ok = [self reallyDrawInMTKView:view startToStartTime:dt];
    context.aborted = !ok;
    if (_context && context) {
        // Explicit draw call (drawSynchronously or drawAsynchronously) that failed.
        dispatch_group_leave(context.group);
        _context = nil;
    }

    if (!context && !ok) {
        // Was a system-initiated draw that failed. Try again later.
        [view setNeedsDisplay:YES];
    }

    if (_total % 10 == 1) {
        iTermPreciseTimerSaveLog([NSString stringWithFormat:@"%@: Dropped frames", _identifier],
                                 [NSString stringWithFormat:@"%0.1f%%\n", 100.0 * ((double)_dropped / (double)MAX(1, _total))]);
        iTermPreciseTimerSaveLog([NSString stringWithFormat:@"%@: Start-to-Start Time (ms)", _identifier],
                                 [_startToStartHistogram stringValue]);
        iTermPreciseTimerSaveLog([NSString stringWithFormat:@"%@: Frames In Flight at Start", _identifier],
                                 [_inFlightHistogram stringValue]);
        iTermPreciseTimerSaveLog([NSString stringWithFormat:@"%@: Current Drawable Time (ms)", _identifier],
                                 [_currentDrawableTimeHistogram stringValue]);
    }
}

- (int)maximumNumberOfFramesInFlight {
    if (![iTermAdvancedSettingsModel throttleMetalConcurrentFrames]) {
        return iTermMetalDriverMaximumNumberOfFramesInFlight;
    }

    const CGFloat slowEnoughToDowngradeThreshold = 0.002;
    const CGFloat fastEnoughToUpgradeThreshold = 0.0005;
    if (_currentDrawableTime.numberOfMeasurements > 5 &&
        _maxFramesInFlight > 1 &&
        _currentDrawableTime.value > slowEnoughToDowngradeThreshold) {
        DLog(@"Moving average of currentDrawable latency of %0.2fms with %@ measurements with mff of %@ is too high. Decrease mff to %@",
             _currentDrawableTime.value * 1000,
             @(_currentDrawableTime.numberOfMeasurements),
             @(_maxFramesInFlight),
             @(_maxFramesInFlight - 1));
        _maxFramesInFlight -= 1;
        [_currentDrawableTime reset];
    } else if (_currentDrawableTime.numberOfMeasurements > 10 &&
               _maxFramesInFlight < iTermMetalDriverMaximumNumberOfFramesInFlight &&
               _currentDrawableTime.value < fastEnoughToUpgradeThreshold) {
        DLog(@"Moving average of currentDrawable latency of %0.2fms with %@ measurements with mff of %@ is low. Increase mff to %@",
              _currentDrawableTime.value * 1000,
              @(_currentDrawableTime.numberOfMeasurements),
              @(_maxFramesInFlight),
              @(_maxFramesInFlight + 1));
        _maxFramesInFlight += 1;
        [_currentDrawableTime reset];
    }
    return _maxFramesInFlight;
}

- (iTermMetalDriverAsyncContext *)newContextForDrawInView:(iTermMetalView *)view count:(int)count {
    iTermMetalDriverAsyncContext *context = [[iTermMetalDriverAsyncContext alloc] init];
    _context = context;
    context.count = count;
    context.group = dispatch_group_create();
    dispatch_group_enter(context.group);
    [view draw];

    return context;
}

- (void)drawAsynchronouslyInView:(iTermMetalView *)view completion:(void (^)(BOOL))completion {
    static _Atomic int count;
    int thisCount = atomic_fetch_add_explicit(&count, 1, memory_order_relaxed);
    DLog(@"Start asynchronous draw of %@ count=%d", view, thisCount);
    iTermMetalDriverAsyncContext *context = [self newContextForDrawInView:view count:count];
    dispatch_group_notify(context.group, dispatch_get_main_queue(), ^{
        DLog(@"Asynchronous draw of %@ completed count=%d", view, thisCount);
        completion(!context.aborted);
    });
}

- (id<MTLTexture>)drawAndCaptureInView:(iTermMetalView *)view {
    _capturedTexture = nil;
    _captureNextFrame = YES;

    iTermMetalDriverAsyncContext *context = [self newContextForDrawInView:view count:0];

    while (dispatch_group_wait(context.group, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC)) != 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }

    if (context.aborted) {
        _capturedTexture = nil;
        return nil;
    }
    id<MTLTexture> result = _capturedTexture;
    _capturedTexture = nil;
    return result;
}

- (void)expireNonASCIIGlyphs {
    DLog(@"On main queue.\n%@", [NSThread callStackSymbols]);
    dispatch_async(_queue, ^{
        DLog(@"On queue: Set _expireNonASCIIGlyphs <- YES");
        self->_expireNonASCIIGlyphs = YES;
    });
}

- (MTLCaptureDescriptor *)triggerProgrammaticCapture:(id<MTLDevice>)device {
    MTLCaptureManager* captureManager = [MTLCaptureManager sharedCaptureManager];
    MTLCaptureDescriptor* captureDescriptor = [[MTLCaptureDescriptor alloc] init];
    NSString *filename = [NSString stringWithFormat:@"/tmp/%@.gputrace", [[NSUUID UUID] UUIDString]];
    captureDescriptor.outputURL = [NSURL fileURLWithPath:filename];
    captureDescriptor.destination = MTLCaptureDestinationGPUTraceDocument;
    captureDescriptor.captureObject = device;

    NSError *error;
    if (![captureManager startCaptureWithDescriptor:captureDescriptor error:&error]) {
        DLog(@"Failed to start capture, error %@", error);
        return nil;
    }
    return captureDescriptor;
}

- (BOOL)reallyDrawInMTKView:(nonnull iTermMetalView *)view startToStartTime:(NSTimeInterval)startToStartTime {
    DLog(@"Draw in %@ for %@", view, self.dataSource);
    // Read the advanced setting once per frame to ensure consistent behavior throughout the frame.
    const BOOL useSynchronizedDrawing = [iTermAdvancedSettingsModel metalSynchronizedDrawing];
    view.presentsWithTransaction = useSynchronizedDrawing;
    @synchronized (self) {
        [_inFlightHistogram addValue:_currentFrames.count];
    }
    if (self.mainThreadState->rows == 0 || self.mainThreadState->columns == 0) {
        DLog(@"  abort: uninitialized");
        [self scheduleDrawIfNeededInView:view];
        return NO;
    }
    self.mainThreadState->maximumExtendedDynamicRangeColorComponentValue = view.window.screen.maximumPotentialExtendedDynamicRangeColorComponentValue;

#if ENABLE_FLAKY_METAL
#warning DO NOT SUBMIT - FLAKY MODE ENABLED
    if (arc4random_uniform(3) == 0) {
        return NO;
    }
#endif

    _total++;
    if (_total % 60 == 0) {
        @synchronized (self) {
            DLog(@"fps=%f (%d in flight)", (_total - _dropped) / ([NSDate timeIntervalSinceReferenceDate] - _startTime), (int)_currentFrames.count);
            DLog(@"%@", _currentFrames);
        }
    }

    if (view.bounds.size.width == 0 || view.bounds.size.height == 0) {
        DLog(@"  abort: 0x0 view");
        return NO;
    }

    iTermMetalFrameData *frameData = [self newFrameDataForView:view];
    frameData.useSynchronizedDrawing = useSynchronizedDrawing;
    if (useSynchronizedDrawing) {
        // Create helper on main thread; it captures iTermMetalLayerBox (thread-safe)
        // and can be used from the private queue without touching NSView.
        frameData.drawableAcquisitionHelper = [view createDrawableAcquisitionHelper];
    }
    DLog(@"allocated metal frame %@", frameData);
    if (VT100GridSizeEquals(frameData.gridSize, VT100GridSizeMake(0, 0))) {
        DLog(@"  abort: 0x0 grid");
        return NO;
    }

    @synchronized(self) {
        const NSInteger framesInFlight = _currentFrames.count;
        const BOOL shouldDrop = (framesInFlight >= [self maximumNumberOfFramesInFlight]);
        if (shouldDrop) {
            DLog(@"  abort: busy (dropped %@%%, number in flight: %d)", @((_dropped * 100)/_total), (int)framesInFlight);
            DLog(@"  current frames:\n%@", _currentFrames);
            _dropped++;
            [self rescheduleAfterFailure];
            return NO;
        }
    }

    if (self.captureDebugInfoForNextFrame) {
        frameData.debugInfo = [[iTermMetalDebugInfo alloc] init];
        frameData.captureDescriptor = [self triggerProgrammaticCapture:frameData.device];
        self.captureDebugInfoForNextFrame = NO;
    }
    if (_total > 1) {
        [_startToStartHistogram addValue:startToStartTime * 1000];
    }
#if ENABLE_PRIVATE_QUEUE
    [self acquireScarceResources:frameData view:view];
    if (!frameData.deferCurrentDrawable) {
        if (frameData.destinationTexture == nil || frameData.renderPassDescriptor == nil) {
            DLog(@"  abort: failed to get drawable or RPD");
            [self rescheduleAfterFailure];
            return NO;
        }
    }
#if ENABLE_UNFAMILIAR_TEXTURE_WORKAROUND
    if (!frameData.textureIsFamiliar) {
        if (_mainThreadState.unfamiliarTextureCount < _maxFramesInFlight) {
            DLog(@"Texture is unfamiliar for %@", frameData);
            self.needsDrawAfterDuration = 0;
        } else {
            DLog(@"Avoid redrawing unfamiliar texture to break loop");
        }
        _mainThreadState.unfamiliarTextureCount += 1;
    } else {
        _mainThreadState.unfamiliarTextureCount = 0;
    }
#endif  // ENABLE_UNFAMILIAR_TEXTURE_WORKAROUND
#endif  // ENABLE_PRIVATE_QUEUE

    @synchronized(self) {
        [_currentFrames addObject:frameData];
    }

    frameData.group = _context.group;
    if (frameData.group) {
        DLog(@"Frame %@ has a group. The context's count is %d", frameData, _context.count);
    }
    _context = nil;

    void (^block)(void) = ^{
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self->_lastFrameTime) {
            [self->_fpsMovingAverage addValue:now - self->_lastFrameTime];
        }
        self->_lastFrameTime = now;

        [self performPrivateQueueSetupForFrameData:frameData view:view];
    };
#if ENABLE_PRIVATE_QUEUE
    [frameData dispatchToPrivateQueue:_queue forPreparation:block];
#else
    block();
#endif

    return YES;
}

#pragma mark - Draw Helpers

// Called on the main queue
- (iTermMetalFrameData *)newFrameDataForView:(iTermMetalView *)view {
    if (![_dataSource metalDriverShouldDrawFrame]) {
        DLog(@"Metal driver declined to draw");
        return nil;
    }
    iTermMetalFrameData *frameData = [[iTermMetalFrameData alloc] initWithView:view
                                                           fullSizeTexturePool:_fullSizeTexturePool];
    frameData.framebufferPixelFormat = _framebufferPixelFormat;

    [frameData measureTimeForStat:iTermMetalFrameDataStatMtExtractFromApp ofBlock:^{
        frameData.viewportSize = self.mainThreadState->viewportSize;
        frameData.extendBackgroundColorIntoMargins = self.mainThreadState->extendBackgroundColorIntoMargins;
        frameData.legacyScrollbarWidth = self.mainThreadState->legacyScrollbarWidth;
        frameData.rightExtraPixels = self.mainThreadState->rightExtraPixels;
        frameData.panelReservationPixels = self.mainThreadState->panelReservationPixels;
        frameData.asciiOffset = self.mainThreadState->asciiOffset;

        // This is the slow part
        frameData.perFrameState = [self->_dataSource metalDriverWillBeginDrawingFrame];
        if ([iTermAdvancedSettingsModel metalKeepWarmWithoutRedrawing]) {
            frameData.resourceRecorder = [[iTermMetalResourceRecorder alloc] init];
        }
        frameData.colorSpace = frameData.perFrameState.colorSpace;

        frameData.rows = [NSMutableArray array];
        frameData.gridSize = frameData.perFrameState.gridSize;

        const CGFloat scale = self.mainThreadState->scale;
        CGSize (^rescale)(CGSize) = ^CGSize(CGSize size) {
            return CGSizeMake(size.width * scale, size.height * scale);
        };
        frameData.cellSize = rescale(frameData.perFrameState.cellSize);
        frameData.cellSizeWithoutSpacing = rescale(frameData.perFrameState.cellSizeWithoutSpacing);
        frameData.glyphSize = self.mainThreadState->glyphSize;
        
        frameData.scale = scale;
        frameData.hasBackgroundImage = frameData.perFrameState.hasBackgroundImage;
        const NSEdgeInsets pointInsets = frameData.perFrameState.extraMargins;
        frameData.extraMargins = NSEdgeInsetsMake(pointInsets.top * scale,
                                                  pointInsets.left * scale,
                                                  pointInsets.bottom * scale,
                                                  pointInsets.right * scale);
        frameData.vmargin = [iTermPreferences topBottomMargins];
        frameData.maximumExtendedDynamicRangeColorComponentValue = self.mainThreadState->maximumExtendedDynamicRangeColorComponentValue;
    }];
    return frameData;
}

#pragma mark - Private Queue Orchestration

// Runs in private queue
- (void)performPrivateQueueSetupForFrameData:(iTermMetalFrameData *)frameData
                                        view:(nonnull iTermMetalView *)view {
    DLog(@"Begin private queue setup for frame %@", frameData);
    if ([iTermAdvancedSettingsModel showMetalFPSmeter]) {
        [frameData.perFrameState setDebugString:[self fpsMeterStringForFrameNumber:frameData.frameNumber]];
    }

    // Get glyph keys, attributes, background colors, etc. from datasource.
    [frameData measureTimeForStat:iTermMetalFrameDataStatPqBuildRowData ofBlock:^{
        [self addRowDataToFrameData:frameData];
    }];

    // If we're rendering to an intermediate texture because there's something complicated
    // behind text and we need to use the fancy subpixel antialiasing algorithm, create it now.
    // This has to be done before updates so the copyBackgroundRenderer's `enabled` flag can be
    // set properly.
    if (!iTermTextIsMonochrome()) {
        [frameData createIntermediateRenderPassDescriptor];
        [frameData createTemporaryRenderPassDescriptor];
    }

    // Set properties of the renderers for values that tend not to change very often and which
    // are used to create transient states. This must happen before creating transient states
    // since renderers use this info to decide if they should return a nil transient state.
    [frameData measureTimeForStat:iTermMetalFrameDataStatPqUpdateRenderers ofBlock:^{
        [self updateRenderersForNewFrameData:frameData];
    }];

    // Create each renderer's transient state, which its per-frame object.
    __block id<MTLCommandBuffer> commandBuffer;
    [frameData measureTimeForStat:iTermMetalFrameDataStatPqCreateTransientStates ofBlock:^{
        commandBuffer = [self->_commandQueue commandBuffer];
        frameData.commandBuffer = commandBuffer;
        [self createTransientStatesWithFrameData:frameData view:view commandBuffer:commandBuffer];
    }];

    // Copy state from frame data to transient states
    [frameData measureTimeForStat:iTermMetalFrameDataStatPqPopulateTransientStates ofBlock:^{
        [self populateTransientStatesWithFrameData:frameData range:NSMakeRange(0, frameData.rows.count)];
    }];

#if !ENABLE_PRIVATE_QUEUE
    [self acquireScarceResources:frameData view:view];
    if (!frameData.deferCurrentDrawable) {
        if (frameData.destinationTexture == nil || frameData.renderPassDescriptor == nil) {
            DLog(@"  abort: failed to get drawable or RPD");
            [self rescheduleAfterFailure];
            [self complete:frameData];
            return;
        }
    }
#endif

    [frameData enqueueDrawCallsWithBlock:^{
        [self enqueueDrawCallsForFrameData:frameData
                             commandBuffer:commandBuffer];
    }];
}

- (void)rescheduleAfterFailure {
    self.needsDrawAfterDuration = MIN(self.needsDrawAfterDuration, 1/120.0);
}

- (void)addRowDataToFrameData:(iTermMetalFrameData *)frameData {
    for (int y = 0; y < frameData.gridSize.height; y++) {
        @autoreleasepool {
            const int columns = frameData.gridSize.width;
            iTermMetalRowData *rowData = [[iTermMetalRowData alloc] init];
            [frameData.rows addObject:rowData];
            rowData.y = y;
            rowData.absLine = y + frameData.perFrameState.firstVisibleAbsoluteLineNumber;
            rowData.keysData = [iTermGlyphKeyData dataOfLength:sizeof(iTermMetalGlyphKey) * columns];
            rowData.attributesData = [iTermAttributesData dataOfLength:sizeof(iTermMetalGlyphAttributes) * columns];
            rowData.backgroundColorRLEData = [iTermBackgroundColorRLEsData dataOfLength:sizeof(iTermMetalBackgroundColorRLE) * columns];
            rowData.screenCharArray = [frameData.perFrameState screenCharArrayForRow:y];
            if (!rowData.screenCharArray) {
                ITDebugAssert(NO);
                rowData.screenCharArray = [ScreenCharArray emptyLineOfLength:columns];
            }
            int drawableGlyphs = 0;
            int rles = 0;
            iTermMarkStyle markStyle;
            BOOL hoverState;
            BOOL lineStyleMark = NO;
            int lineStyleMarkRightInset = 0;
            NSDate *date;
            BOOL belongsToBlock;
            NSUInteger glyphKeyCount;
            BOOL hasUnderlineOrStrikethrough;
            iTermColumnGeometry *columnGeometry = nil;
            [frameData.perFrameState metalGetGlyphKeysData:rowData.keysData
                                             glyphKeyCount:&glyphKeyCount
                                                attributes:rowData.attributesData.mutableBytes
                                                 imageRuns:rowData.imageRuns
                                            kittyImageRuns:rowData.kittyImageRuns
                                                background:rowData.backgroundColorRLEData.mutableBytes
                                                  rleCount:&rles
                                                 markStyle:&markStyle
                                                hoverState:&hoverState
                                             lineStyleMark:&lineStyleMark
                                   lineStyleMarkRightInset:&lineStyleMarkRightInset
                                                       row:y
                                                     width:columns
                                                  bidiInfo:rowData.screenCharArray.bidiInfo
                                            drawableGlyphs:&drawableGlyphs
                                                      date:&date
                                            belongsToBlock:&belongsToBlock
                               hasUnderlineOrStrikethrough:&hasUnderlineOrStrikethrough
                                            columnGeometry:&columnGeometry];
            rowData.glyphKeyCount = glyphKeyCount;
            rowData.columnGeometry = columnGeometry;
            rowData.backgroundColorRLEData.length = rles * sizeof(iTermMetalBackgroundColorRLE);
            rowData.date = date;
            rowData.numberOfBackgroundRLEs = rles;
            rowData.belongsToBlock = belongsToBlock;
            rowData.hasUnderlineOrStrikethrough = hasUnderlineOrStrikethrough;
            rowData.numberOfDrawableGlyphs = drawableGlyphs;
            ITConservativeBetaAssert(drawableGlyphs <= rowData.keysData.length / sizeof(iTermMetalGlyphKey),
                                     @"Have %@ drawable glyphs with %@ glyph keys",
                                     @(drawableGlyphs),
                                     @(rowData.keysData.length / sizeof(iTermMetalGlyphKey)));
            rowData.lineAttribute = rowData.screenCharArray.metadata.lineAttribute;
            rowData.markStyle = markStyle;
            rowData.hoverState = hoverState;
            rowData.lineStyleMark = lineStyleMark;
            rowData.lineStyleMarkRightInset = lineStyleMarkRightInset;
            [rowData.keysData checkForOverrun];
            [rowData.attributesData checkForOverrun];
            [rowData.backgroundColorRLEData checkForOverrun];
            [frameData.debugInfo addRowData:rowData];
        }
    }
}

- (BOOL)shouldCreateIntermediateRenderPassDescriptor:(iTermMetalFrameData *)frameData {
    return !iTermTextIsMonochrome();
}

- (void)updateRenderersForNewFrameData:(iTermMetalFrameData *)frameData {
    [self updateTextRendererForFrameData:frameData];
    [self updateBackgroundImageRendererForFrameData:frameData];
    [self updateCopyBackgroundRendererForFrameData:frameData];
    [self updateBadgeRendererForFrameData:frameData];
    [self updateBroadcastStripesRendererForFrameData:frameData];
    [self updateCursorGuideRendererForFrameData:frameData];
    [self updateIndicatorRendererForFrameData:frameData];
    [self updateTimestampsRendererForFrameData:frameData];
    [self updateArrowStyleMarkRendererForFrameData:frameData];

    [self.cellRenderers enumerateObjectsUsingBlock:^(id<iTermMetalCellRenderer>  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if (!obj.rendererDisabled) {
            [frameData.debugInfo addCellRenderer:obj];
        }
    }];
}

- (void)createTransientStatesWithFrameData:(iTermMetalFrameData *)frameData
                                      view:(nonnull iTermMetalView *)view
                             commandBuffer:(id<MTLCommandBuffer>)commandBuffer {
    iTermCellRenderConfiguration *cellConfiguration = frameData.cellConfiguration;

    [commandBuffer enqueue];
    commandBuffer.label = @"Draw Terminal";
    for (id<iTermMetalRenderer> renderer in self.nonCellRenderers) {
        if (renderer.rendererDisabled) {
            continue;
        }
        [frameData measureTimeForStat:renderer.createTransientStateStat ofBlock:^{
            __kindof iTermMetalRendererTransientState * _Nullable tState =
            [renderer createTransientStateForConfiguration:cellConfiguration
                                             commandBuffer:commandBuffer];
            if (tState) {
                [frameData setTransientState:tState forRenderer:renderer];
                [frameData.debugInfo addTransientState:tState];
                tState.debugInfo = frameData.debugInfo;
            }
        }];
    };

    for (id<iTermMetalCellRenderer> renderer in self.cellRenderers) {
        if (renderer.rendererDisabled) {
            continue;
        }
        [frameData measureTimeForStat:renderer.createTransientStateStat ofBlock:^{
            __kindof iTermMetalCellRendererTransientState *tState =
                [renderer createTransientStateForCellConfiguration:cellConfiguration
                                                     commandBuffer:commandBuffer];
            if (tState) {
                [frameData setTransientState:tState forRenderer:renderer];
                [frameData.debugInfo addTransientState:tState];
            }
        }];
    };
}

// Called when all renderers have transient state
- (void)populateTransientStatesWithFrameData:(iTermMetalFrameData *)frameData
                                       range:(NSRange)range {
    [self populateMarginRendererTransientStateWithFrameData:frameData];
    [self populateCopyBackgroundRendererTransientStateWithFrameData:frameData];
    [self populateCursorRendererTransientStateWithFrameData:frameData];
    [self populateTextAndBackgroundRenderersTransientStateWithFrameData:frameData];
    [self populateBadgeRendererTransientStateWithFrameData:frameData];
    [self populateMarkRendererTransientStateWithFrameData:frameData];
    [self populateCursorGuideRendererTransientStateWithFrameData:frameData];
    [self populateHighlightRowRendererTransientStateWithFrameData:frameData];
    [self populateTimestampsRendererTransientStateWithFrameData:frameData];
    [self populateFlashRendererTransientStateWithFrameData:frameData];
    [self populateImageRendererTransientStateWithFrameData:frameData];
    [self populateBackgroundImageRendererTransientStateWithFrameData:frameData];
    [self populateBlockRendererTransientStateWithFrameData:frameData];
    [self populateTerminalButtonRendererTransientStateWithFrameData:frameData];
    [self populateRectangleRendererTransientStateWithFrameData:frameData];
    [self populateUnderlineRendererTransientStateWithFrameData:frameData];
    [self populateUnderlineCompositeRendererTransientStateWithFrameData:frameData];
    [self populateKittyImageRendererTransientStateWithFrameData:frameData];
}

- (id<MTLTexture>)destinationTextureForFrameData:(iTermMetalFrameData *)frameData {
    if (frameData.debugInfo) {
        // Render to offscreen first
        const MTLPixelFormat pixelFormat = _framebufferPixelFormat;
        MTLTextureDescriptor *textureDescriptor =
            [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pixelFormat
                                                               width:frameData.destinationDrawable.texture.width
                                                              height:frameData.destinationDrawable.texture.height
                                                           mipmapped:NO];
        id<MTLTexture> texture = [frameData.device newTextureWithDescriptor:textureDescriptor];
        texture.label = @"Offscreen destination";
        // fp16 (HDR cursor) is 2 bytes/sample, 8-bit is 1; the byte metadata must
        // match the actual format or the debug read-back over/under-runs.
        const NSUInteger bytesPerSample = iTermBitsPerSampleForPixelFormat(pixelFormat) / 8;
        const NSUInteger width = frameData.destinationDrawable.texture.width;
        const NSUInteger height = frameData.destinationDrawable.texture.height;
        [iTermTexture setBytesPerRow:width * 4 * bytesPerSample
                         rawDataSize:width * height * 4 * bytesPerSample
                     samplesPerPixel:4
                          forTexture:texture];
        return texture;
    } else {
        // Render directly to drawable
        id<MTLTexture> texture = frameData.destinationDrawable.texture;
        texture.label = @"Drawable destination";
        return texture;
    }
}

#if ENABLE_UNFAMILIAR_TEXTURE_WORKAROUND
- (BOOL)textureIsFamiliar:(id<MTLTexture>)texture {
    // -compact only does its job if you manually insert a nil pointer!
    // https://stackoverflow.com/questions/31322290/nspointerarray-weird-compaction/40274426
    [_familiarTextures addPointer:nil];
    [_familiarTextures compact];

    for (id candidate in _familiarTextures) {
        if (candidate == texture) {
            return YES;
        }
    }
    return NO;
}
#endif

// Main thread
- (void)acquireScarceResources:(iTermMetalFrameData *)frameData view:(iTermMetalView *)view {
    const NSTimeInterval timeout = iTermMetalView.drawableTimeout;

    if (_captureNextFrame) {
        // Render to an offscreen texture only — no drawable or presentation needed.
        [frameData measureTimeForStat:iTermMetalFrameDataStatMtGetRenderPassDescriptor ofBlock:^{
            frameData.renderPassDescriptor = [frameData newRenderPassDescriptorWithLabel:@"Offscreen capture texture"
                                                                                    fast:NO];
        }];
        frameData.destinationTexture = frameData.renderPassDescriptor.colorAttachments[0].texture;

    } else if (frameData.debugInfo) {
        [frameData measureTimeForStat:iTermMetalFrameDataStatMtGetRenderPassDescriptor ofBlock:^{
            frameData.renderPassDescriptor = [frameData newRenderPassDescriptorWithLabel:@"Offscreen debug texture"
                                                                                    fast:NO];
            frameData.debugRealRenderPassDescriptor = [view currentRenderPassDescriptorWithTimeout:timeout];
        }];
        [frameData measureTimeForStat:iTermMetalFrameDataStatMtGetCurrentDrawable ofBlock:^{
            frameData.destinationDrawable = view.currentDrawable;
            frameData.destinationTexture = frameData.renderPassDescriptor.colorAttachments[0].texture;
        }];

    } else {
        const BOOL synchronousDraw = (_context.group != nil);
        frameData.deferCurrentDrawable = frameData.useSynchronizedDrawing && !synchronousDraw;
        if (!frameData.deferCurrentDrawable) {
            NSTimeInterval duration = [frameData measureTimeForStat:iTermMetalFrameDataStatMtGetCurrentDrawable ofBlock:^{
                frameData.destinationDrawable = [view currentDrawableWithTimeout:timeout];
                frameData.destinationTexture = [self destinationTextureForFrameData:frameData];
#if ENABLE_UNFAMILIAR_TEXTURE_WORKAROUND
                frameData.textureIsFamiliar = [self textureIsFamiliar:frameData.destinationDrawable.texture];
                if (!frameData.textureIsFamiliar) {
                    [_familiarTextures addPointer:(__bridge void *)frameData.destinationDrawable.texture];
                }
                while (_familiarTextures.count > _maxFramesInFlight) {
                    [_familiarTextures removePointerAtIndex:0];
                }
#endif
            }];
            [_currentDrawableTime addValue:duration];
            [_currentDrawableTimeHistogram addValue:duration * 1000];
            if (frameData.destinationDrawable == nil) {
                DLog(@"YIKES! Failed to get a drawable. %@/%@", self, frameData);
                return;
            }
        }

        [frameData measureTimeForStat:iTermMetalFrameDataStatMtGetRenderPassDescriptor ofBlock:^{
            if (frameData.deferCurrentDrawable) {
                frameData.renderPassDescriptor = [frameData newRenderPassDescriptorWithLabel:@"RPD for deferred draw" fast:YES];
            } else {
                frameData.renderPassDescriptor = [view currentRenderPassDescriptorWithTimeout:timeout];
            }
        }];
        if (frameData.renderPassDescriptor == nil) {
            DLog(@"YIKES! Failed to get an RPD. %@/%@", self, frameData);
            return;
        }
    }
}

- (void)enqueueDrawCallsForFrameData:(iTermMetalFrameData *)frameData
                       commandBuffer:(id<MTLCommandBuffer>)commandBuffer {
    DLog(@"  enqueueDrawCallsForFrameData %@", frameData);

    NSString *firstLabel;
    if (frameData.intermediateRenderPassDescriptor) {
        firstLabel = @"Draw content behind text";
    } else {
        firstLabel = @"Draw bg and text";
    }
    [self updateRenderEncoderForCurrentPass:frameData
                                      label:firstLabel];

    [self drawContentBehindTextWithFrameData:frameData];

    // If we're using an intermediate render pass, copy from it to the view for final steps.
    if (frameData.intermediateRenderPassDescriptor) {
        frameData.currentPass = frameData.currentPass + 1;
        [self updateRenderEncoderForCurrentPass:frameData label:@"Copy bg and render text"];
        [self drawRenderer:_copyBackgroundRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueCopyBackground];
    }

    const BOOL useMultiPassUnderlines = ([iTermAdvancedSettingsModel useMultiPassUnderlineRenderer] &&
                                         frameData.hasUnderlines);
    if (useMultiPassUnderlines) {
        // Ensure the render target preserves its contents when we create new encoders later.
        // The first encoder may have used loadAction=Clear; subsequent ones must use Load.
        frameData.renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadActionLoad;

        // Switch to texture T (text offscreen, clear transparent).
        [frameData.renderEncoder endEncoding];
        [frameData updateRenderEncoderWithRenderPassDescriptor:frameData.textOffscreenRPD
                                                          stat:iTermMetalFrameDataStatNA
                                                         label:@"Draw text to offscreen T"];
    }

    [self drawCellRenderer:_textRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawText];

    if (useMultiPassUnderlines) {
        // Switch back to the main render target. Only text should draw to T.
        [frameData.renderEncoder endEncoding];
        [self updateRenderEncoderForCurrentPass:frameData label:@"Post-text rendering"];

        iTermUnderlineRendererTransientState *ulState =
            [frameData transientStateForRenderer:_underlineRenderer];

        // Draw strikethrough directly to render target (no smear subtraction).
        ulState.drawMode = DrawModeStrikethrough;
        [self drawCellRenderer:_underlineRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlines];

        // Switch to texture U (underline offscreen, clear transparent).
        [frameData.renderEncoder endEncoding];
        [frameData updateRenderEncoderWithRenderPassDescriptor:frameData.underlineOffscreenRPD
                                                          stat:iTermMetalFrameDataStatNA
                                                         label:@"Draw underlines to offscreen U"];

        // Draw underlines to U (will be smeared in composite pass).
        ulState.drawMode = DrawModeUnderlines;
        [self drawCellRenderer:_underlineRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlines];

        // Switch back to the main render target.
        [frameData.renderEncoder endEncoding];
        [self updateRenderEncoderForCurrentPass:frameData label:@"Composite underlines"];

        [self drawRenderer:_underlineCompositeRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlineComposite];
    } else if ([iTermAdvancedSettingsModel useMultiPassUnderlineRenderer] &&
               frameData.strikethroughSpanData.length > 0) {
        // Strikethrough only (no underlines) — draw directly to render target.
        // Text was rendered directly (useMultiPassUnderlines is NO) but the text
        // shader suppressed strikethroughs, so draw them here.
        iTermUnderlineRendererTransientState *ulState =
            [frameData transientStateForRenderer:_underlineRenderer];
        ulState.drawMode = DrawModeStrikethrough;
        [self drawCellRenderer:_underlineRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlines];
    }

    const BOOL cursorPartsDrawnUnderImages = [self drawCursorPartsUnderKittyImagesOverTextWithFrameData:frameData];
    _kittyImageRenderer.layer = iTermKittyImageLayerOverText;
    [self drawCellRenderer:_kittyImageRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawImage];

    [self drawCellRenderer:_imageRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawImage];

    [self drawCellRenderer:_lineStyleMarkRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawMarks];

    [self drawCellRenderer:_arrowStyleMarkRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawMarks];

    [self drawCellRenderer:_blockRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawBlocks];

    switch ([self cursorGuidePlacementWithFrameData:frameData]) {
        case iTermCursorGuidePlacementBelowText:
            break;
        case iTermCursorGuidePlacementAboveText:
            [self drawCellRenderer:_cursorGuideRenderer
                         frameData:frameData
                              stat:iTermMetalFrameDataStatPqEnqueueDrawCursorGuide];
            break;
        case iTermCursorGuidePlacementAboveTextAroundBlockCursor:
            [self drawCursorGuideWithFrameData:frameData insideBlockCursor:NO];
            break;
    }

    [self drawCursorAfterTextWithFrameData:frameData partsDrawnUnderImages:cursorPartsDrawnUnderImages];

    if (_terminalButtonRenderer) {
        [self drawCellRenderer:_pillBackgroundRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawButtons];
        [self drawCellRenderer:_terminalButtonRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawButtons];
    }

    [self drawCellRenderer:_rectangleRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawRectangles];

    if (!frameData.perFrameState.haveOffscreenCommandLine) {
        [self drawRenderer:_indicatorRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawIndicators];
        [self drawRenderer:_flashRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawFullScreenFlash];
    }

    [self drawCellRenderer:_timestampsRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawTimestamps];

    [self drawRenderer:_offscreenCommandLineBackgroundRenderer
             frameData:frameData
                  stat:iTermMetalFrameDataStatPqEnqueueDrawOffscreenCommandLineBg];

    [self drawCellRenderer:_offscreenCommandLineBackgroundColorRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawOffscreenCommandLineBgColors];
    const BOOL osclMultiPassUnderlines = ([iTermAdvancedSettingsModel useMultiPassUnderlineRenderer] &&
                                          frameData.offscreenUnderlineSpanData.length > 0 &&
                                          frameData.textOffscreenRPD);
    if (osclMultiPassUnderlines) {
        // Draw offscreen command line underlines with full smear compositing (matching legacy renderer).
        iTermUnderlineRendererTransientState *ulState =
            [frameData transientStateForRenderer:_underlineRenderer];
        CGFloat savedOffset = ulState.verticalOffset;
        const CGFloat osclVerticalOffset = frameData.scale * (frameData.vmargin - iTermOffscreenCommandLineVerticalPadding + 1);

        // Swap in offscreen spans and vertical offset.
        [ulState setSpansWithUnderlineData:frameData.offscreenUnderlineSpanData
                         strikethroughData:frameData.offscreenStrikethroughSpanData];
        ulState.verticalOffset = osclVerticalOffset;

        // Draw strikethrough directly to render target (no smear).
        ulState.drawMode = DrawModeStrikethrough;
        [self drawCellRenderer:_underlineRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlines];

        // Reuse T: switch to texture T (clears to transparent), draw offscreen text.
        [frameData.renderEncoder endEncoding];
        [frameData updateRenderEncoderWithRenderPassDescriptor:frameData.textOffscreenRPD
                                                          stat:iTermMetalFrameDataStatNA
                                                         label:@"Offscreen cmd line text to T"];
        [self drawCellRenderer:_offscreenCommandLineTextRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawOffscreenCommandLineFg];

        // Reuse U: switch to texture U (clears to transparent), draw offscreen underlines.
        [frameData.renderEncoder endEncoding];
        [frameData updateRenderEncoderWithRenderPassDescriptor:frameData.underlineOffscreenRPD
                                                          stat:iTermMetalFrameDataStatNA
                                                         label:@"Offscreen cmd line underlines to U"];
        ulState.drawMode = DrawModeUnderlines;
        [self drawCellRenderer:_underlineRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlines];

        // Switch back to render target and composite with scissor rect to avoid processing
        // the entire viewport for just one row.
        [frameData.renderEncoder endEncoding];
        [self updateRenderEncoderForCurrentPass:frameData label:@"Composite offscreen cmd line underlines"];

        // The offscreen command line is at the top of the screen.
        // In Metal window coordinates, y=0 is at the top.
        // The viewport dimensions are already in pixels (scaled).
        const NSUInteger osclPixelHeight = (NSUInteger)([self offscreenCommandLineHeight:frameData] * frameData.scale);
        MTLScissorRect scissor = {
            .x = 0,
            .y = 0,
            .width = frameData.viewportSize.x,
            .height = MIN(frameData.viewportSize.y, osclPixelHeight)
        };
        [frameData.renderEncoder setScissorRect:scissor];

        iTermUnderlineCompositeRendererTransientState *compositeState =
            [frameData transientStateForRenderer:_underlineCompositeRenderer];
        compositeState.textTexture = frameData.textOffscreenRPD.colorAttachments[0].texture;
        compositeState.underlineTexture = frameData.underlineOffscreenRPD.colorAttachments[0].texture;
        compositeState.solidMode = [iTermAdvancedSettingsModel solidUnderlines];

        [self drawRenderer:_underlineCompositeRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlineComposite];

        // Reset scissor to full viewport for subsequent drawing.
        MTLScissorRect fullViewport = {
            .x = 0,
            .y = 0,
            .width = frameData.viewportSize.x,
            .height = frameData.viewportSize.y
        };
        [frameData.renderEncoder setScissorRect:fullViewport];

        // Restore main grid spans.
        [ulState setSpansWithUnderlineData:frameData.underlineSpanData
                         strikethroughData:frameData.strikethroughSpanData];
        ulState.verticalOffset = savedOffset;
    } else {
        // Draw text directly when not doing multi-pass underline compositing.
        [self drawCellRenderer:_offscreenCommandLineTextRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawOffscreenCommandLineFg];

        if ([iTermAdvancedSettingsModel useMultiPassUnderlineRenderer] &&
            frameData.offscreenStrikethroughSpanData.length > 0) {
            // Only strikethrough, no underlines — draw directly.
            iTermUnderlineRendererTransientState *ulState =
                [frameData transientStateForRenderer:_underlineRenderer];
            CGFloat savedOffset = ulState.verticalOffset;
            [ulState setSpansWithUnderlineData:frameData.offscreenUnderlineSpanData
                             strikethroughData:frameData.offscreenStrikethroughSpanData];
            ulState.verticalOffset = frameData.scale * (frameData.vmargin - iTermOffscreenCommandLineVerticalPadding + 1);
            ulState.drawMode = DrawModeStrikethrough;
            [self drawCellRenderer:_underlineRenderer
                         frameData:frameData
                              stat:iTermMetalFrameDataStatPqEnqueueDrawUnderlines];
            [ulState setSpansWithUnderlineData:frameData.underlineSpanData
                             strikethroughData:frameData.strikethroughSpanData];
            ulState.verticalOffset = savedOffset;
        }
    }

    if (frameData.perFrameState.haveOffscreenCommandLine) {
        [self drawRenderer:_indicatorRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawIndicators];
        [self drawRenderer:_flashRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawFullScreenFlash];
    }

    [self drawCellRenderer:_highlightRowRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawHighlightRow];

    [self finishDrawingWithCommandBuffer:commandBuffer
                               frameData:frameData];
}

#pragma mark - Update Renderers

- (void)updateTextRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_textRenderer.rendererDisabled) {
        return;
    }
    [self configureTextRenderer:_textRenderer frameData:frameData];
    [self configureTextRenderer:_offscreenCommandLineTextRenderer frameData:frameData];
}

- (void)configureTextRenderer:(iTermTextRenderer *)textRenderer
                    frameData:(iTermMetalFrameData *)frameData {
    __weak __typeof(self) weakSelf = self;
    CGSize cellSize = frameData.cellSize;
    CGSize glyphSize = frameData.glyphSize;
    CGFloat scale = frameData.scale;
    __weak iTermMetalFrameData *weakFrameData = frameData;

    // Set up the ASCII fast path
    [textRenderer setASCIICellSize:cellSize
                            offset:frameData.asciiOffset
                        descriptor:[frameData.perFrameState characterSourceDescriptorForASCIIWithGlyphSize:glyphSize
                                                                                               asciiOffset:frameData.asciiOffset]
                creationIdentifier:[frameData.perFrameState metalASCIICreationIdentifierWithOffset:frameData.asciiOffset]
                          creation:^NSDictionary<NSNumber *, iTermCharacterBitmap *> *(char c, iTermASCIITextureAttributes attributes) {
        __typeof(self) strongSelf = weakSelf;
        iTermMetalFrameData *strongFrameData = weakFrameData;
        if (strongSelf && strongFrameData) {
            return [strongSelf dictionaryForASCIICharacter:c
                                            withAttributes:attributes
                                                 frameData:strongFrameData
                                                 glyphSize:glyphSize
                                                     scale:scale];
        } else {
            return nil;
        }
    }];
}

- (NSDictionary<NSNumber *, iTermCharacterBitmap *> *)dictionaryForASCIICharacter:(char)c
                                                                   withAttributes:(iTermASCIITextureAttributes)attributes
                                                                        frameData:(iTermMetalFrameData *)frameData
                                                                        glyphSize:(CGSize)glyphSize
                                                                            scale:(CGFloat)scale {
    static const int typefaceMask = ((1 << iTermMetalGlyphKeyTypefaceNumberOfBitsNeeded) - 1);
    iTermMetalGlyphKey glyphKey = {
        .type = iTermMetalGlyphTypeRegular,
        .typeface = (attributes & typefaceMask),
        .thinStrokes = !!(attributes & iTermASCIITextureAttributesThinStrokes),
        .payload.regular = {
            .code = c,
            .combiningSuccessor = 0,
            .isComplex = NO,
            .boxDrawing = NO,
            .drawable = YES,
        }
    };
    BOOL emoji = NO;
    // Don't need to pass predecessor or successor because ASCII never has combining spacing marks.
    return [frameData.perFrameState metalImagesForGlyphKey:&glyphKey
                                               asciiOffset:frameData.asciiOffset
                                                      size:glyphSize
                                                     scale:scale
                                                     emoji:&emoji];
}

- (void)updateArrowStyleMarkRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_arrowStyleMarkRenderer.rendererDisabled) {
        return;
    }
    [_arrowStyleMarkRenderer updateForCellConfiguration:frameData.cellConfiguration
                                          successColor:frameData.perFrameState.markSuccessColor
                                            otherColor:frameData.perFrameState.markOtherColor
                                          failureColor:frameData.perFrameState.markFailureColor];
}

- (void)updateBackgroundImageRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_backgroundImageRenderer.rendererDisabled) {
        return;
    }
    iTermBackgroundImageMode mode;
    iTermImageWrapper *backgroundImage = [frameData.perFrameState metalBackgroundImageGetMode:&mode];
    [_backgroundImageRenderer setImage:backgroundImage
                                  mode:mode
                                 frame:frameData.perFrameState.relativeFrame
                         containerRect:frameData.perFrameState.containerRect
                                 color:frameData.perFrameState.defaultBackgroundColor
                            colorSpace:frameData.perFrameState.colorSpace
                               context:frameData.framePoolContext];
}

- (void)updateCopyBackgroundRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_copyBackgroundRenderer.rendererDisabled) {
        return;
    }
    _copyBackgroundRenderer.enabled = (frameData.intermediateRenderPassDescriptor != nil);
    // Enable copy-to-drawable when using deferred drawable acquisition
    _copyToDrawableRenderer.enabled = frameData.deferCurrentDrawable;
    _underlineCompositeRenderer.enabled = [iTermAdvancedSettingsModel useMultiPassUnderlineRenderer];
}

- (void)updateBadgeRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_badgeRenderer.rendererDisabled) {
        return;
    }
    [_badgeRenderer setBadgeImage:frameData.perFrameState.badgeImage
                       colorSpace:frameData.perFrameState.colorSpace
                          context:frameData.framePoolContext];
}

- (void)updateIndicatorRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_indicatorRenderer.rendererDisabled) {
        return;
    }
    const CGFloat scale = frameData.scale;
    NSRect frame = NSMakeRect(0,
                              0,
                              frameData.viewportSize.x / scale,
                              frameData.viewportSize.y / scale);
    [_indicatorRenderer reset];
    [frameData.perFrameState enumerateIndicatorsInFrame:frame block:^(iTermIndicatorDescriptor * _Nonnull indicator) {
        [self->_indicatorRenderer addIndicator:indicator
                                    colorSpace:frameData.perFrameState.colorSpace
                                       context:frameData.framePoolContext];
    }];
}

- (void)updateBroadcastStripesRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_broadcastStripesRenderer.rendererDisabled) {
        return;
    }
    _broadcastStripesRenderer.enabled = frameData.perFrameState.showBroadcastStripes;
    [_broadcastStripesRenderer setColorSpace:frameData.perFrameState.colorSpace];
}

- (void)updateCursorGuideRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_cursorGuideRenderer.rendererDisabled) {
        return;
    }
    [_cursorGuideRenderer setColor:frameData.perFrameState.cursorGuideColor];
    _cursorGuideRenderer.enabled = frameData.perFrameState.cursorGuideEnabled;
}

- (void)updateTimestampsRendererForFrameData:(iTermMetalFrameData *)frameData {
    if (_timestampsRenderer.rendererDisabled) {
        return;
    }
    _timestampsRenderer.enabled = frameData.perFrameState.timestampsEnabled;
}

#pragma mark - Populate Transient States

- (void)populateCopyBackgroundRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (_copyBackgroundRenderer.rendererDisabled) {
        return;
    }
    // Copy state
    iTermCopyBackgroundRendererTransientState *copyState = [frameData transientStateForRenderer:_copyBackgroundRenderer];
    copyState.sourceTexture = frameData.intermediateRenderPassDescriptor.colorAttachments[0].texture;

    iTermCopyToDrawableRendererTransientState *dState = [frameData transientStateForRenderer:_copyToDrawableRenderer];
    if (frameData.deferCurrentDrawable && iTermTextIsMonochrome()) {
        // In monochrome deferred mode, we render to renderPassDescriptor (an offscreen texture)
        // and need to copy from it to the drawable.
        dState.sourceTexture = frameData.renderPassDescriptor.colorAttachments[0].texture;
    } else {
        dState.sourceTexture = frameData.temporaryRenderPassDescriptor.colorAttachments[0].texture;
    }
}

- (void)populateCursorRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (_underlineCursorRenderer.rendererDisabled &&
        _barCursorRenderer.rendererDisabled &&
        _blockCursorRenderer.rendererDisabled &&
        _imeCursorRenderer.rendererDisabled) {
        return;
    }

    // Update glyph attributes for block cursor if needed.
    iTermMetalCursorInfo *cursorInfo = [frameData.perFrameState metalDriverCursorInfo];
    if (!cursorInfo.frameOnly &&
        cursorInfo.cursorVisible &&
        cursorInfo.shouldDrawText &&
        cursorInfo.coord.y >= 0 &&
        cursorInfo.coord.y < frameData.gridSize.height &&
        cursorInfo.coord.x < frameData.gridSize.width) {
        iTermMetalRowData *rowWithCursor = frameData.rows[cursorInfo.coord.y];
        iTermMetalGlyphAttributes *glyphAttributes = (iTermMetalGlyphAttributes *)rowWithCursor.attributesData.mutableBytes;
        // The foreground was already crossfaded by the per-frame state. Crossfade
        // the background the glyph is drawn over the same way so its antialiasing
        // matches the box cursor fading underneath.
        const vector_float4 cursorBg = simd_make_float4(cursorInfo.cursorColor.redComponent,
                                                        cursorInfo.cursorColor.greenComponent,
                                                        cursorInfo.cursorColor.blueComponent,
                                                        1);
        const CGFloat fade = cursorInfo.fadeAlpha;
        // During a slide the box can straddle two columns. Each covered
        // column's foreground was crossfaded by coverage in the per-frame
        // state, so crossfade the background its glyph is antialiased against
        // by the same amount. At rest this touches only coord.x.
        const int width = frameData.gridSize.width;
        [cursorInfo enumerateBoxCoverageInRowOfWidth:width block:^(int x, CGFloat coverage) {
            const CGFloat t = coverage * fade;
            // The cursor's own cell uses the background computed for the cursor; a neighbor the
            // box is sliding over uses that cell's background. The text renderer decides HDR text
            // for the column from it, not from the mixed color below.
            const vector_float4 normalBg = (x == cursorInfo.coord.x) ? cursorInfo.backgroundColor : glyphAttributes[x].backgroundColor;
            [cursorInfo recordNormalBackgroundColor:normalBg forColumn:x];
            if (t >= 1.0) {
                glyphAttributes[x].foregroundColor = cursorInfo.textColor;
                glyphAttributes[x].backgroundColor = cursorBg;
            } else {
                glyphAttributes[x].backgroundColor = simd_mix(normalBg, cursorBg, simd_make_float4(t, t, t, t));
            }
            glyphAttributes[x].hasUnderlineColor = NO;
        }];
        [rowWithCursor.attributesData checkForOverrun];
    }

    // On a natural-width row the cursors are drawn where their columns are, as in
    // the legacy renderer.
    const CGPoint cursorPixelOffset = cursorInfo.drawingPixelOffset;
    const CGFloat cursorWidthInCells = cursorInfo.widthInCells;
    if (cursorInfo.copyMode) {
        iTermCopyModeCursorRendererTransientState *tState = [frameData transientStateForRenderer:_copyModeCursorRenderer];
        // The width decides the size of the texture that setting `selecting` makes, so it is set
        // first.
        tState.doubleWidth = cursorInfo.copyModeCursorDoubleWidth;
        tState.selecting = cursorInfo.copyModeCursorSelecting;
        tState.coord = cursorInfo.copyModeCursorCoord;
        tState.pixelOffset = cursorInfo.copyModeDrawingPixelOffset;
    }
    const CGFloat cursorFadeAlpha = cursorInfo.fadeAlpha;
    if (cursorInfo.cursorVisible && cursorInfo.password) {
        iTermCursorRendererTransientState *tState = [frameData transientStateForRenderer:_keyCursorRenderer];
        tState.coord = cursorInfo.coord;
        // The key doesn't slide, so it gets only the column shift.
        tState.pixelOffset = CGPointMake(cursorInfo.columnLeftShift * cursorInfo.scale, 0);
        tState.fadeAlpha = cursorFadeAlpha;
        tState.backgroundIsDark = SIMDPerceivedBrightness(cursorInfo.backgroundColor) < 0.5;
    } else if (cursorInfo.cursorVisible) {
        switch (cursorInfo.type) {
            case CURSOR_UNDERLINE: {
                iTermCursorRendererTransientState *tState = [frameData transientStateForRenderer:_underlineCursorRenderer];
                tState.coord = cursorInfo.coord;
                tState.color = cursorInfo.cursorColor;
                tState.useHDRCursor = cursorInfo.useHDRWhite;
                tState.hdrBrightness = cursorInfo.hdrBrightness;
                tState.doubleWidth = cursorInfo.doubleWidth;
                tState.widthInCells = cursorWidthInCells;
                tState.pixelOffset = cursorPixelOffset;
                tState.fadeAlpha = cursorFadeAlpha;

                iTermCursorRendererTransientState *shadowTState = [frameData transientStateForRenderer:_horizontalShadowCursorRenderer];
                shadowTState.coord = cursorInfo.coord;
                shadowTState.color = cursorInfo.cursorColor;
                shadowTState.doubleWidth = cursorInfo.doubleWidth;
                shadowTState.widthInCells = cursorWidthInCells;
                shadowTState.pixelOffset = cursorPixelOffset;
                shadowTState.fadeAlpha = cursorFadeAlpha;
                break;
            }
            case CURSOR_BOX: {
                iTermCursorRendererTransientState *tState = [frameData transientStateForRenderer:_blockCursorRenderer];
                tState.coord = cursorInfo.coord;
                tState.color = cursorInfo.cursorColor;
                tState.useHDRCursor = cursorInfo.useHDRWhite;
                tState.hdrBrightness = cursorInfo.hdrBrightness;
                tState.doubleWidth = cursorInfo.doubleWidth;
                tState.widthInCells = cursorWidthInCells;
                tState.fadeAlpha = cursorFadeAlpha;
                tState.pixelOffset = cursorPixelOffset;

                tState = [frameData transientStateForRenderer:_frameCursorRenderer];
                tState.coord = cursorInfo.coord;
                tState.color = cursorInfo.cursorColor;
                tState.doubleWidth = cursorInfo.doubleWidth;
                tState.widthInCells = cursorWidthInCells;
                tState.fadeAlpha = cursorFadeAlpha;
                tState.pixelOffset = cursorPixelOffset;
                break;
            }
            case CURSOR_VERTICAL: {
                iTermCursorRendererTransientState *tState = [frameData transientStateForRenderer:_barCursorRenderer];
                tState.coord = cursorInfo.coord;
                tState.color = cursorInfo.cursorColor;
                tState.useHDRCursor = cursorInfo.useHDRWhite;
                tState.hdrBrightness = cursorInfo.hdrBrightness;
                // The bar is a fixed width, so it goes at its column's left edge.
                tState.pixelOffset = cursorInfo.columnPixelOffset;
                tState.fadeAlpha = cursorFadeAlpha;

                iTermCursorRendererTransientState *shadowTState = [frameData transientStateForRenderer:_verticalShadowCursorRenderer];
                shadowTState.coord = cursorInfo.coord;
                shadowTState.color = cursorInfo.cursorColor;
                shadowTState.pixelOffset = cursorInfo.columnPixelOffset;
                shadowTState.fadeAlpha = cursorFadeAlpha;
                break;
            }
            case CURSOR_DEFAULT:
                break;
        }
    }

    iTermMetalIMEInfo *imeInfo = frameData.perFrameState.imeInfo;
    if (imeInfo) {
        iTermCursorRendererTransientState *tState = [frameData transientStateForRenderer:_imeCursorRenderer];
        tState.coord = imeInfo.cursorCoord;
        tState.color = imeInfo.cursorColor;
        tState.pixelOffset = CGPointMake(imeInfo.columnShift * cursorInfo.scale, 0);
    }
}

- (void)populateBadgeRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (_badgeRenderer.rendererDisabled) {
        return;
    }
    iTermBadgeRendererTransientState *tState = [frameData transientStateForRenderer:_badgeRenderer];
    tState.sourceRect = frameData.perFrameState.badgeSourceRect;
    tState.destinationRect = frameData.perFrameState.badgeDestinationRect;
}

// Tells the text renderer where a filled box cursor is. Glyphs in the columns
// it covers keep their normal colors, and the fragment shader draws pixels
// inside the cursor box in the cursor text color. Coloring by pixel keeps a
// glyph that spans cells, such as a ligature, from taking the cursor color
// outside the cursor, and follows the box exactly while it slides.
// Must run after the per-frame state has built the cursor row. Issue 13203.
- (void)configureCursorTextForTextState:(iTermTextRendererTransientState *)textState
                              frameData:(iTermMetalFrameData *)frameData
               drawOffscreenCommandLine:(BOOL)drawOffscreenCommandLine {
    iTermTextCursorInfo info;
    memset(&info, 0, sizeof(info));
    iTermMetalCursorInfo *cursorInfo = [frameData.perFrameState metalDriverCursorInfo];
    const VT100GridCoord coord = cursorInfo.coord;
    const BOOL enabled = (!drawOffscreenCommandLine &&
                          cursorInfo.recolorsText &&
                          coord.y >= 0 &&
                          coord.y < (int)frameData.rows.count);
    if (enabled) {
        // Use the box cursor's own geometry and slide offset, which can differ
        // from the cell (line spacing, the fullHeightCursor setting, smooth
        // typing). The block cursor renderer gets the same pixelOffset in
        // populateCursorRendererTransientStateWithFrameData:.
        const CGRect frame = iTermBlockCursorFrame(textState.cellConfiguration,
                                                   coord,
                                                   cursorInfo.widthInCells,
                                                   cursorInfo.drawingPixelOffset);
        info.rect = simd_make_float4(CGRectGetMinX(frame),
                                     CGRectGetMinY(frame),
                                     CGRectGetMaxX(frame),
                                     CGRectGetMaxY(frame));
        info.color = cursorInfo.boxTextColor;
        info.color.w = 1;
        info.enabled = 1;
        // The character on an opaque cursor is not HDR text. While the cursor fades with
        // Smooth Blink, the boost comes back as the cursor fades out. Whether it may be boosted
        // is decided against the cell's own background, as for the same character without a
        // cursor (iTermPIUHDREligible), so the decision does not change during the fade.
        // This reads the HDR info, so -configureHDRTextForTextState:frameData: runs first.
        const vector_float4 cellBackground = cursorInfo.backgroundColor;
        const CGFloat cellComponents[3] = { cellBackground.x, cellBackground.y, cellBackground.z };
        info.hdrGain = [iTermHDRTextUnderFadingCursor gainForTextGain:textState.hdrTextInfo.gain
                                                            fadeAlpha:cursorInfo.fadeAlpha
                                                       cellBackground:cellComponents];
    }
    textState.cursorTextInfo = info;
    [textState setCursorRow:coord.y
                firstColumn:cursorInfo.normalTextColorsFirstColumn
                      count:enabled ? cursorInfo.normalTextColorsCount : 0
           normalTextColors:cursorInfo.normalTextColors
     normalBackgroundColors:cursorInfo.normalBackgroundColors];
}

// Tells the text renderer how much to brighten this frame's text. Only nonzero
// work when the framebuffer is fp16: with an 8-bit framebuffer anything above
// reference white would just clip, so the gain is forced to 1 there.
- (void)configureHDRTextForTextState:(iTermTextRendererTransientState *)textState
                           frameData:(iTermMetalFrameData *)frameData {
    iTermTextHDRInfo info;
    memset(&info, 0, sizeof(info));
    info.gain = 1;
    info.headroom = 1;
    if (_framebufferPixelFormat == MTLPixelFormatRGBA16Float) {
        const float gain = [frameData.perFrameState metalDriverHDRTextGain];
        if (gain > 1) {
            info.gain = gain;
            info.headroom = MAX(1, [frameData.perFrameState metalDriverHDRTextHeadroom]);
        }
    }
    textState.hdrTextInfo = info;
}

// The meaning of drawOffscreenCommandLine is:
//   nil - just draw
//   @YES - draw only first line
//   @NO - draw all but first line
- (iTermTextRendererTransientState *)_populateTextRenderer:(iTermTextRenderer *)textRenderer
                                             withFrameData:(iTermMetalFrameData *)frameData
                                  drawOffscreenCommandLine:(NSNumber *)drawOffscreenCommandLine
                                       suppressedTopHeight:(CGFloat)suppressedTopHeight {
    // Update the text renderer's transient state with current glyphs and colors.
    const CGFloat scale = frameData.scale;
    iTermTextRendererTransientState *textState = [frameData transientStateForRenderer:textRenderer];
    if (_expireNonASCIIGlyphs) {
        DLog(@"Will expire non-ascii glyphs. Set _expireNonASCIIGlyphs <- NO");
        _expireNonASCIIGlyphs = NO;
        [textState expireNonASCIIGlyphs];
    }

    // Set the background texture if one is available.
    textState.backgroundTexture = frameData.intermediateRenderPassDescriptor.colorAttachments[0].texture;

    // Configure underlines
    iTermMetalUnderlineDescriptor asciiUnderlineDescriptor;
    iTermMetalUnderlineDescriptor nonAsciiUnderlineDescriptor;
    iTermMetalUnderlineDescriptor strikethroughUnderlineDescriptor;
    [frameData.perFrameState metalGetUnderlineDescriptorsForASCII:&asciiUnderlineDescriptor
                                                         nonASCII:&nonAsciiUnderlineDescriptor
                                                    strikethrough:&strikethroughUnderlineDescriptor];
    textState.asciiUnderlineDescriptor = asciiUnderlineDescriptor;
    textState.nonAsciiUnderlineDescriptor = nonAsciiUnderlineDescriptor;
    textState.strikethroughUnderlineDescriptor = strikethroughUnderlineDescriptor;
    textState.suppressUnderlines = [iTermAdvancedSettingsModel useMultiPassUnderlineRenderer];

    CGSize glyphSize = textState.cellConfiguration.glyphSize;

    [self configureHDRTextForTextState:textState frameData:frameData];
    [self configureCursorTextForTextState:textState
                                frameData:frameData
                 drawOffscreenCommandLine:drawOffscreenCommandLine.boolValue];
    textState.suppressedTopHeight = suppressedTopHeight;
    [frameData.rows enumerateObjectsUsingBlock:^(iTermMetalRowData * _Nonnull rowData, NSUInteger idx, BOOL * _Nonnull stop) {
        const NSRange markedRangeOnLine = NSMakeRange(NSNotFound, 0);
        if (drawOffscreenCommandLine) {
            if (drawOffscreenCommandLine.boolValue && idx != 0) {
                return;
            }
            if (!drawOffscreenCommandLine.boolValue && idx == 0) {
                return;
            }
        }
        // Marked text's cells carry its underline (see iTermMarkedTextLayout), so it needs no
        // marked range here. A range would be in logical columns and miss on right-to-left rows.
        iTermMetalGlyphKey *glyphKeys = (iTermMetalGlyphKey *)rowData.keysData.mutableBytes;

        if (!textRenderer.rendererDisabled) {
            ITConservativeBetaAssert(rowData.numberOfDrawableGlyphs * sizeof(iTermMetalGlyphKey) <= rowData.keysData.length,
                                     @"Need %@ bytes of glyph keys but have %@",
                                     @(rowData.numberOfDrawableGlyphs * sizeof(iTermMetalGlyphKey)),
                                     @(rowData.keysData.length));
            const iTermColumnEdges columnEdges = [rowData columnEdgesForPixelCellWidth:textState.cellConfiguration.cellSize.width];
            [textState setGlyphKeysData:rowData.keysData
                          glyphKeyCount:rowData.glyphKeyCount
                                  count:rowData.numberOfDrawableGlyphs
                         attributesData:rowData.attributesData
                                    row:rowData.y
                 backgroundColorRLEData:rowData.backgroundColorRLEData
                      markedRangeOnLine:markedRangeOnLine
                            columnEdges:columnEdges
                                context:textState.poolContext
                               creation:^NSDictionary<NSNumber *, iTermCharacterBitmap *> * _Nonnull(int gkIndex, BOOL *emoji) {
                                   return [frameData.perFrameState metalImagesForGlyphKey:&glyphKeys[gkIndex]
                                                                              asciiOffset:frameData.asciiOffset
                                                                                     size:glyphSize
                                                                                    scale:scale
                                                                                    emoji:emoji];
                               }];

            // Compute underline/strikethrough spans for multi-pass rendering.
            // Offscreen command line spans go to separate arrays (different vertical offset).
            if (rowData.hasUnderlineOrStrikethrough || markedRangeOnLine.length > 0) {
                const BOOL isOffscreen = [drawOffscreenCommandLine isEqual:@YES];
                const iTermMetalGlyphAttributes *attrs =
                    (const iTermMetalGlyphAttributes *)rowData.attributesData.bytes;
                iTermBidiDisplayInfo *bidiInfo = rowData.screenCharArray.bidiInfo;
                [textState computeUnderlineSpansFromAttributes:attrs
                                                        count:frameData.gridSize.width
                                                          row:rowData.y
                                            markedRangeOnLine:markedRangeOnLine
                                                         line:rowData.screenCharArray.line
                                                   lineLength:(int)rowData.screenCharArray.length
                                                   inverseLUT:bidiInfo ? bidiInfo.inverseLUT : NULL
                                                 inverseLUTLen:bidiInfo ? bidiInfo.inverseLUTCount : 0
                                                lineAttribute:rowData.lineAttribute
                                                  columnEdges:columnEdges
                                               underlineSpans:isOffscreen ? frameData.offscreenUnderlineSpanData : frameData.underlineSpanData
                                           strikethroughSpans:isOffscreen ? frameData.offscreenStrikethroughSpanData : frameData.strikethroughSpanData];
            }
        }
        [rowData.keysData checkForOverrun];
    }];
    return textState;
}

- (void)_populateBackgroundRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermBackgroundColorRendererTransientState *backgroundState = [frameData transientStateForRenderer:_backgroundColorRenderer];
    backgroundState.defaultBackgroundColor = frameData.perFrameState.processedDefaultBackgroundColor;

    if (!_backgroundColorRenderer.rendererDisabled) {
        BOOL (^comparator)(iTermMetalRowData *obj1, iTermMetalRowData *obj2) = ^BOOL(iTermMetalRowData *obj1, iTermMetalRowData *obj2) {
            const NSUInteger count = obj1.numberOfBackgroundRLEs;
            if (count != obj2.numberOfBackgroundRLEs) {
                return NO;
            }
            const iTermMetalBackgroundColorRLE *array1 = (const iTermMetalBackgroundColorRLE *)obj1.backgroundColorRLEData.mutableBytes;
            const iTermMetalBackgroundColorRLE *array2 = (const iTermMetalBackgroundColorRLE *)obj2.backgroundColorRLEData.mutableBytes;
            for (int i = 0; i < count; i++) {
                if (array1[i].color.x != array2[i].color.x ||
                    array1[i].color.y != array2[i].color.y ||
                    array1[i].color.z != array2[i].color.z ||
                    array1[i].color.w != array2[i].color.w ||
                    array1[i].count != array2[i].count) {
                    return NO;
                }
            }
            // Rows drawn as one quad must also have their columns in the same places. The
            // geometry cache gives rows with the same content the same geometry object.
            return obj1.columnGeometry == obj2.columnGeometry;
        };
        [frameData.rows enumerateCoalescedObjectsWithComparator:comparator block:^(iTermMetalRowData *rowData, NSUInteger count) {
            [backgroundState setColorRLEs:(const iTermMetalBackgroundColorRLE *)rowData.backgroundColorRLEData.mutableBytes
                                    count:rowData.numberOfBackgroundRLEs
                                      row:rowData.y
                            repeatingRows:count
                              columnEdges:[rowData columnEdgesForPixelCellWidth:backgroundState.cellConfiguration.cellSize.width]
                                omitClear:NO];
        }];
        backgroundState.suppressedBottomHeight = frameData.perFrameState.pointsOnBottomToSuppressDrawing;
        backgroundState.suppressedTopHeight = [self offscreenCommandLineHeight:frameData];
    }
}

- (void)_populateOffscreenCommandLineBackgroundRendererWithFrameData:(iTermMetalFrameData *)frameData {
    if (!_offscreenCommandLineBackgroundRenderer.rendererDisabled) {
        iTermOffscreenCommandLineBackgroundRendererTransientState *offscreenState = [frameData transientStateForRenderer:_offscreenCommandLineBackgroundRenderer];
        if (!frameData.perFrameState.haveOffscreenCommandLine) {
            offscreenState.shouldDraw = NO;
        } else {
            offscreenState.shouldDraw = YES;
            [offscreenState setOutlineColor:frameData.perFrameState.offscreenCommandLineOutlineColor
                     defaultBackgroundColor:frameData.perFrameState.processedDefaultBackgroundColor
                            backgroundColor:frameData.perFrameState.offscreenCommandLineBackgroundColor
                                  rowHeight:frameData.cellSize.height];
        }
    }
}

- (void)populateTextAndBackgroundRenderersTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (_textRenderer.rendererDisabled && _backgroundColorRenderer.rendererDisabled) {
        return;
    }

    [self _populateOffscreenCommandLineBackgroundRendererWithFrameData:frameData];

    // Initialize span data for multi-pass underline rendering.
    frameData.hasUnderlines = NO;
    frameData.underlineSpanData = [[NSMutableData alloc] init];
    frameData.offscreenUnderlineSpanData = [[NSMutableData alloc] init];
    frameData.offscreenStrikethroughSpanData = [[NSMutableData alloc] init];
    frameData.strikethroughSpanData = [[NSMutableData alloc] init];

    iTermTextRendererTransientState *textState;
    if (frameData.perFrameState.haveOffscreenCommandLine && !_offscreenCommandLineTextRenderer.rendererDisabled) {
        textState = [self _populateTextRenderer:_textRenderer 
                                  withFrameData:frameData
                       drawOffscreenCommandLine:@NO
                            suppressedTopHeight:[self offscreenCommandLineHeight:frameData]];
    } else {
        textState = [self _populateTextRenderer:_textRenderer
                                  withFrameData:frameData
                       drawOffscreenCommandLine:nil
                            suppressedTopHeight:0];
    }

    [self _populateBackgroundRendererTransientStateWithFrameData:frameData];

    // Tell the text state that it's done getting row data.
    if (!_textRenderer.rendererDisabled) {
        [textState willDraw];
    }

    const float verticalOffset = frameData.scale * (frameData.vmargin - iTermOffscreenCommandLineVerticalPadding + 1);
    if (!_offscreenCommandLineTextRenderer.rendererDisabled) {
        _offscreenCommandLineTextRenderer.verticalOffset = verticalOffset;
        if (frameData.perFrameState.haveOffscreenCommandLine) {
            textState = [self _populateTextRenderer:_offscreenCommandLineTextRenderer
                                      withFrameData:frameData
                           drawOffscreenCommandLine:@YES
                                suppressedTopHeight:0];
            [textState willDraw];
        }
    }

    frameData.hasUnderlines = (frameData.underlineSpanData.length > 0 ||
                                frameData.offscreenUnderlineSpanData.length > 0);
    if (!_offscreenCommandLineBackgroundColorRenderer.rendererDisabled &&
        frameData.perFrameState.haveOffscreenCommandLine) {
        iTermBackgroundColorRendererTransientState *osclBottomState = [frameData transientStateForRenderer:_offscreenCommandLineBackgroundColorRenderer];
        osclBottomState.verticalOffset = verticalOffset;
        osclBottomState.defaultBackgroundColor = simd_make_float4(0, 0, 0, 0);

        [osclBottomState setColorRLEs:frameData.rows[0].backgroundColorRLEData.mutableBytes
                                count:frameData.rows[0].numberOfBackgroundRLEs
                                  row:0
                        repeatingRows:1
                          columnEdges:[frameData.rows[0] columnEdgesForPixelCellWidth:osclBottomState.cellConfiguration.cellSize.width]
                            omitClear:YES];
    }
}

- (NSString *)fpsMeterStringForFrameNumber:(int)frameNumber {
    const double period = [_fpsMovingAverage value];
    double fps = 1.0 / period;
    if (period < 0.001) {
        fps = 0;
    }
    return [NSString stringWithFormat:@" [Frame %d: %d fps] ", frameNumber, (int)round(fps)];
}

- (void)populateMarkRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    [self populateArrowStyleMarkRendererTransientStateWithFrameData:frameData];
    [self populateLineStyleMarkRendererTransientStateWithFrameData:frameData];
}

- (void)populateArrowStyleMarkRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermMarkRendererTransientState *tState = [frameData transientStateForRenderer:_arrowStyleMarkRenderer];
    [frameData.rows enumerateObjectsUsingBlock:^(iTermMetalRowData * _Nonnull rowData, NSUInteger idx, BOOL * _Nonnull stop) {
        if (VT100GridRangeContains(frameData.perFrameState.linesToSuppressDrawing, rowData.y)) {
            return;
        }
        if (rowData.belongsToBlock) {
            return;
        }
        if (!rowData.lineStyleMark || rowData.hasFold) {
            [tState setMarkStyle:rowData.markStyle row:idx];
        }
    }];
}

- (void)populateLineStyleMarkRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermLineStyleMarkRendererTransientState *tState = [frameData transientStateForRenderer:_lineStyleMarkRenderer];
    const NSRange selectedCommandRegion = frameData.perFrameState.selectedCommandRegion;
    [frameData.rows enumerateObjectsUsingBlock:^(iTermMetalRowData * _Nonnull rowData, NSUInteger idx, BOOL * _Nonnull stop) {
        if (VT100GridRangeContains(frameData.perFrameState.linesToSuppressDrawing, rowData.y)) {
            return;
        }
        if (selectedCommandRegion.length > 0 && NSLocationInRange(rowData.absLine, selectedCommandRegion)) {
            // Don't draw line-style mark in selected command region.
            return;
        }
        if (selectedCommandRegion.length > 0 && rowData.absLine == NSMaxRange(selectedCommandRegion) + 1) {
            // Don't draw line-style mark immediately after selected command region.
            return;
        }
        if (rowData.lineStyleMark) {
            [tState setMarkStyle:rowData.markStyle row:idx rightInset:rowData.lineStyleMarkRightInset];
        }
    }];
    tState.colors = frameData.perFrameState.lineStyleMarkColors;
}

- (void)populateHighlightRowRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermHighlightRowRendererTransientState *tState = [frameData transientStateForRenderer:_highlightRowRenderer];
    [frameData.perFrameState metalEnumerateHighlightedRows:^(vector_float3 color, NSTimeInterval age, int row) {
        const CGFloat opacity = MAX(0, PTYTextViewHighlightLineAnimationDuration - age);
        [tState setOpacity:opacity color:color row:row];
    }];
}

- (void)populateCursorGuideRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermCursorGuideRendererTransientState *tState = [frameData transientStateForRenderer:_cursorGuideRenderer];
    iTermMetalCursorInfo *cursorInfo = frameData.perFrameState.metalDriverCursorInfo;
    if (cursorInfo.coord.y >= 0 &&
        cursorInfo.coord.y < frameData.gridSize.height) {
        const int row = frameData.perFrameState.metalDriverCursorInfo.coord.y;
        if (VT100GridRangeContains(frameData.perFrameState.linesToSuppressDrawing, row)) {
            [tState setRow:-1];
        } else {
            [tState setRow:row];
        }
    } else {
        [tState setRow:-1];
    }
}

- (void)populateTimestampsRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermTimestampsRendererTransientState *tState = [frameData transientStateForRenderer:_timestampsRenderer];
    if (frameData.perFrameState.timestampsEnabled) {
        tState.useThinStrokes = frameData.perFrameState.thinStrokesForTimestamps;
        tState.antialiased = frameData.perFrameState.asciiAntiAliased;
        tState.backgroundColor = frameData.perFrameState.timestampsBackgroundColor;
        tState.textColor = frameData.perFrameState.timestampsTextColor;
        tState.fontInfo = frameData.perFrameState.timestampFontInfo;
        if (frameData.perFrameState.haveOffscreenCommandLine) {
            tState.obscured = frameData.cellSize.height / frameData.scale + iTermOffscreenCommandLineVerticalPadding * 2;
        } else {
            tState.obscured = 0;
        }
        tState.timestampBaseline = frameData.perFrameState.timestampBaseline;
        tState.timestamps = [frameData.rows mapWithBlock:^id(iTermMetalRowData *row) {
            return row.date;
        }];
    }
}

- (void)populateFlashRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermFullScreenFlashRendererTransientState *tState = [frameData transientStateForRenderer:_flashRenderer];
    tState.color = frameData.perFrameState.fullScreenFlashColor;
}

- (CGFloat)offscreenCommandLineHeight:(iTermMetalFrameData *)frameData {
    if (!_offscreenCommandLineBackgroundColorRenderer.rendererDisabled &&
        frameData.perFrameState.haveOffscreenCommandLine) {
        return [iTermOffscreenCommandLineBackgroundRendererTransientState heightForScale:frameData.scale
                                                                               rowHeight:frameData.cellSize.height
                                                                          topExtraMargin:frameData.perFrameState.extraMargins.top];
    }
    return 0;
}

- (void)populateMarginRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermMarginRendererTransientState *tState = [frameData transientStateForRenderer:_marginRenderer];
    tState.regularHorizontalColor = frameData.perFrameState.colorForHorizontalMargins;
    tState.regularVerticalColor = frameData.perFrameState.colorForVerticalMargins;

    if (frameData.extendBackgroundColorIntoMargins && frameData.perFrameState.softAlternateScreenMode) {
        [frameData.rows enumerateObjectsUsingBlock:^(iTermMetalRowData *rowData, NSUInteger idx, BOOL * _Nonnull stop) {
            const iTermMetalBackgroundColorRLE *rles = (const iTermMetalBackgroundColorRLE *)rowData.backgroundColorRLEData.bytes;
            const NSInteger count = rowData.numberOfBackgroundRLEs;
            if (count > 0) {
                [tState addExtensionWithColor:rles[0].color left:YES row:idx];
                [tState addExtensionWithColor:rles[count - 1].color left:NO row:idx];
            }
        }];
    }
    tState.suppressedTopHeight = [self offscreenCommandLineHeight:frameData];
}

- (void)populateBlockRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermBlockRendererTransientState *tState = [frameData transientStateForRenderer:_blockRenderer];
    tState.regularColor = frameData.perFrameState.defaultTextColor;
    tState.hoverColor = frameData.perFrameState.blockHoverColor;
    [frameData.rows enumerateObjectsUsingBlock:^(iTermMetalRowData * _Nonnull rowData, NSUInteger idx, BOOL * _Nonnull stop) {
        if (VT100GridRangeContains(frameData.perFrameState.linesToSuppressDrawing, rowData.y)) {
            return;
        }
        if (rowData.belongsToBlock) {
            [tState addRow:idx hasFold:rowData.hasFold hoverState:rowData.hoverState];
        }
    }];
}

- (void)populateKittyImageRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (!_kittyImageRenderer) {
        return;
    }
    iTermKittyImageRendererTransientState *tState = [frameData transientStateForRenderer:_kittyImageRenderer];
    tState.visibleRect = frameData.perFrameState.adjustedDocumentVisibleRect;
    tState.totalScrollbackOverflow = frameData.perFrameState.totalScrollbackOverflow;
    tState.firstVisibleAbsLine = frameData.perFrameState.firstVisibleAbsoluteLineNumber;
    for (iTermKittyImageDraw *draw in frameData.perFrameState.kittyImageDraws) {
        [tState addDraw:draw];
    }
    [frameData.rows enumerateObjectsUsingBlock:^(iTermMetalRowData * _Nonnull rowData, NSUInteger idx, BOOL * _Nonnull stop) {
        if (rowData.kittyImageRuns.count) {
            [tState addRuns:rowData.kittyImageRuns];
        }
    }];
}

- (void)populateRectangleRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (!_rectangleRenderer) {
        return;
    }
    iTermRectangleRendererTransientState *tState = [frameData transientStateForRenderer:_rectangleRenderer];
    if (frameData.perFrameState.hasSelectedCommand) {
        VT100GridRect rect = frameData.perFrameState.selectedCommandRect;
        const CGFloat scale = tState.cellConfiguration.scale;
        [tState addFrameRectangleWithMinXPixels:0
                                      minYCells:rect.origin.y
                                    widthPixels:tState.configuration.viewportSize.x
                                    heightCells:rect.size.height
                                thickness:1.0
                                   insets:NSEdgeInsetsMake(-1, 1, 0, 2)
                                    color:frameData.perFrameState.selectedCommandOutlineColors[1]];
        [tState addFrameRectangleWithMinXPixels:0
                                      minYCells:rect.origin.y
                                    widthPixels:tState.configuration.viewportSize.x
                                    heightCells:rect.size.height
                                thickness:1.0
                                   insets:NSEdgeInsetsMake(-2, 0, -1, 1)
                                    color:frameData.perFrameState.selectedCommandOutlineColors[0]];
        const vector_float4 shadeColor = frameData.perFrameState.shadeColor;
        if (rect.origin.y > 0) {
            [tState addRectangleWithMinXPixels:0
                                     minYCells:0
                                   widthPixels:tState.configuration.viewportSize.x
                                   heightCells:rect.origin.y
                                  insets:NSEdgeInsetsMake(0, 0, 2, 1)
                                   color:shadeColor];
        }
        const int firstRowBeneath = rect.origin.y + rect.size.height;
        if (firstRowBeneath < tState.cellConfiguration.gridSize.height) {
            [tState addRectangleWithMinXPixels:0
                                     minYCells:firstRowBeneath
                                   widthPixels:tState.configuration.viewportSize.x
                                   heightCells:tState.cellConfiguration.gridSize.height - firstRowBeneath
                                  insets:NSEdgeInsetsMake(2, 0, 0, 1)
                                   color:shadeColor];
        }
        if (!frameData.perFrameState.forceRegularBottomMargin) {
            // Draw shade over bottom margin + excess area
            const CGFloat bottomMarginPt = (frameData.viewportSize.y - tState.margins.top) / scale;
            [tState addRectangleWithMinXPixels:0
                                     minYCells:tState.cellConfiguration.gridSize.height
                                   widthPixels:tState.configuration.viewportSize.x
                                   heightCells:1
                                  insets:NSEdgeInsetsMake(0, 0, -bottomMarginPt, 1)
                                   color:shadeColor];
        }

        if (frameData.perFrameState.pointsOnBottomToSuppressDrawing > 0) {
            const CGFloat y = frameData.perFrameState.pointsOnBottomToSuppressDrawing * frameData.scale;
            [tState setClipRect:NSMakeRect(0,
                                           y,
                                           frameData.viewportSize.x,
                                           MAX(0, frameData.viewportSize.y - y))];
        }
    }
}

- (void)populateUnderlineRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (!_underlineRenderer || ![iTermAdvancedSettingsModel useMultiPassUnderlineRenderer]) {
        return;
    }
    iTermUnderlineRendererTransientState *tState = [frameData transientStateForRenderer:_underlineRenderer];

    iTermMetalUnderlineDescriptor asciiUnderlineDescriptor;
    iTermMetalUnderlineDescriptor nonAsciiUnderlineDescriptor;
    iTermMetalUnderlineDescriptor strikethroughDescriptor;
    [frameData.perFrameState metalGetUnderlineDescriptorsForASCII:&asciiUnderlineDescriptor
                                                        nonASCII:&nonAsciiUnderlineDescriptor
                                                   strikethrough:&strikethroughDescriptor];
    tState.asciiUnderlineDescriptor = asciiUnderlineDescriptor;
    tState.nonAsciiUnderlineDescriptor = nonAsciiUnderlineDescriptor;
    tState.strikethroughDescriptor = strikethroughDescriptor;
    tState.asciiOffset = frameData.asciiOffset;
    [tState setSpansWithUnderlineData:frameData.underlineSpanData
                    strikethroughData:frameData.strikethroughSpanData];
}

- (void)populateUnderlineCompositeRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (!_underlineCompositeRenderer ||
        ![iTermAdvancedSettingsModel useMultiPassUnderlineRenderer] ||
        !frameData.hasUnderlines) {
        return;
    }
    [frameData createUnderlineOffscreenRenderPassDescriptors];
    iTermUnderlineCompositeRendererTransientState *tState =
        [frameData transientStateForRenderer:_underlineCompositeRenderer];
    tState.textTexture = frameData.textOffscreenRPD.colorAttachments[0].texture;
    tState.underlineTexture = frameData.underlineOffscreenRPD.colorAttachments[0].texture;
    tState.solidMode = [iTermAdvancedSettingsModel solidUnderlines];
}

- (void)populateTerminalButtonRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    if (!_terminalButtonRenderer || !_pillBackgroundRenderer) {
        return;
    }
    iTermTerminalButtonRendererTransientState *tState = [frameData transientStateForRenderer:_terminalButtonRenderer];

    const long long firstLine = frameData.perFrameState.firstVisibleAbsoluteLineNumber;
    for (iTermTerminalButton *button in frameData.perFrameState.terminalButtons) {
        if (button.absCoordForDesiredFrame.y < firstLine ||
            button.absCoordForDesiredFrame.y >= firstLine + frameData.perFrameState.gridSize.height) {
            continue;
        }
        if (VT100GridRangeContains(frameData.perFrameState.linesToSuppressDrawing, (button.absCoordForDesiredFrame.y - firstLine))) {
            continue;
        }

        [tState addButton:button
             onScreenLine:button.absCoordForDesiredFrame.y - firstLine
                   column:button.absCoordForDesiredFrame.x
          foregroundColor:frameData.perFrameState.defaultTextColor
          backgroundColor:frameData.perFrameState.defaultBackgroundColor
            selectedColor:frameData.perFrameState.selectedBackgroundColor
                    shift:button.shift * frameData.scale
             sizeInPoints:button.desiredFrame.size
extraIdentifyingInfoForIcon:button.extraIdentifyingInfoForIcon];
    }

    // Populate pill backgrounds
    if (frameData.perFrameState.buttonPillInfos.count > 0) {
        iTermPillBackgroundRendererTransientState *bgTState = [frameData transientStateForRenderer:_pillBackgroundRenderer];
        DLog(@"Processing %lu pill infos, firstLine=%lld gridHeight=%d",
             (unsigned long)frameData.perFrameState.buttonPillInfos.count,
             firstLine,
             frameData.perFrameState.gridSize.height);
        for (iTermButtonPillInfo *pillInfo in frameData.perFrameState.buttonPillInfos) {
            // Calculate screen line from absolute line, same as buttons
            const long long screenLine = pillInfo.absLine - firstLine;
            DLog(@"Pill absLine=%lld screenLine=%lld rect=%@",
                 pillInfo.absLine, screenLine, NSStringFromRect(pillInfo.rect));
            if (screenLine < 0 || screenLine >= frameData.perFrameState.gridSize.height) {
                DLog(@"Skipping pill - out of bounds");
                continue;
            }
            [bgTState addPillWithRect:pillInfo.rect
                    dividerXPositions:pillInfo.dividerXPositions
                      foregroundColor:frameData.perFrameState.defaultTextColor
                      backgroundColor:frameData.perFrameState.defaultBackgroundColor
                  pressedSegmentIndex:pillInfo.pressedButtonIndex
                                 line:(int)screenLine];
        }
    }
}

- (void)populateImageRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermImageRendererTransientState *tState = [frameData transientStateForRenderer:_imageRenderer];
    tState.firstVisibleAbsoluteLineNumber = frameData.perFrameState.firstVisibleAbsoluteLineNumber;
    [frameData.rows enumerateObjectsUsingBlock:^(iTermMetalRowData * _Nonnull row, NSUInteger idx, BOOL * _Nonnull stop) {
        [row.imageRuns enumerateObjectsUsingBlock:^(iTermMetalImageRun * _Nonnull imageRun, NSUInteger idx, BOOL * _Nonnull stop) {
            [tState addRun:imageRun];
        }];
    }];
}

- (void)populateBackgroundImageRendererTransientStateWithFrameData:(iTermMetalFrameData *)frameData {
    iTermBackgroundImageRendererTransientState *tState =
        [frameData transientStateForRenderer:_backgroundImageRenderer];
    tState.computedAlpha = iTermAlphaValueForBottomView(1 - frameData.perFrameState.transparencyAlpha,
                                                        frameData.perFrameState.blend);
    tState.edgeInsets = frameData.perFrameState.edgeInsets;
}

#pragma mark - Draw

- (id<MTLBuffer>)bufferWithContentsOfDestinationTextureInFrameData:(iTermMetalFrameData *)frameData
                                                             label:(NSString *)label {
    // Blit to shared buffer so CPU can see it
    id<MTLBlitCommandEncoder> blitter = [frameData.commandBuffer blitCommandEncoder];
    blitter.label = [NSString stringWithFormat:@"Get debug pixels for %@", label];
    // fp16 (HDR cursor) is 2 bytes/sample, 8-bit is 1; the buffer and stride must
    // match the destination texture's format or the blit over/under-runs.
    const NSUInteger bytesPerSample = iTermBitsPerSampleForPixelFormat(frameData.destinationTexture.pixelFormat) / 8;
    NSUInteger bytesPerRow = frameData.destinationTexture.width * 4 * bytesPerSample;
    NSUInteger length = bytesPerRow * frameData.destinationTexture.height;
    id<MTLBuffer> buffer = [frameData.device newBufferWithLength:length options:MTLResourceStorageModeShared];
    [blitter copyFromTexture:frameData.destinationTexture
                 sourceSlice:0
                 sourceLevel:0
                sourceOrigin:MTLOriginMake(0, 0, 0)
                  sourceSize:MTLSizeMake(frameData.destinationTexture.width, frameData.destinationTexture.height, 1)
                    toBuffer:buffer
           destinationOffset:0
      destinationBytesPerRow:bytesPerRow
    destinationBytesPerImage:length];
    [blitter endEncoding];

    return buffer;
}

- (void)copyToDrawableFromTexture:(id<MTLTexture>)sourceTexture
         withRenderPassDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor
                            label:(NSString *)label
                        frameData:(iTermMetalFrameData *)frameData {
    // Copy from texture to drawable
    [frameData updateRenderEncoderWithRenderPassDescriptor:renderPassDescriptor
                                                      stat:iTermMetalFrameDataStatNA
                                                     label:label];
    if (!_copyOffscreenRenderer) {
        _copyOffscreenRenderer = [[iTermCopyOffscreenRenderer alloc] initWithDevice:frameData.device];
        _copyOffscreenRenderer.enabled = YES;
    }

    iTermCopyOffscreenRendererTransientState *tState =
        [_copyOffscreenRenderer createTransientStateForConfiguration:frameData.cellConfiguration
                                                       commandBuffer:frameData.commandBuffer];
    tState.sourceTexture = sourceTexture;
    tState.debugInfo = frameData.debugInfo;
    tState.resourceRecorder = frameData.resourceRecorder;
    [_copyOffscreenRenderer drawWithFrameData:frameData transientState:tState];
    [frameData.renderEncoder endEncoding];
}

// frameData's renderEncoder must have just had -endEncoding called on it at this point.
// It will be left in the same state.
- (void)copyOffscreenTextureToDrawableInFrameData:(iTermMetalFrameData *)frameData {
    [self copyToDrawableFromTexture:frameData.destinationTexture
           withRenderPassDescriptor:frameData.debugRealRenderPassDescriptor
                              label:@"copy offscreen to drawable"
                          frameData:frameData];
}

- (void)drawRenderer:(id<iTermMetalRenderer>)renderer
           frameData:(iTermMetalFrameData *)frameData
                stat:(iTermMetalFrameDataStat)stat {
    if (renderer.rendererDisabled) {
        return;
    }

    const NSUInteger before = frameData.debugInfo.numberOfRecordedDraws;
    [frameData measureTimeForStat:stat ofBlock:^{
        iTermMetalRendererTransientState *state = [frameData transientStateForRenderer:renderer];
        state.sequenceNumber = frameData.numberOfRenderersDrawn;
        frameData.numberOfRenderersDrawn = frameData.numberOfRenderersDrawn + 1;

        // NOTE: State may be nil if we determined it should be skipped early on.
        if (state != nil && !state.skipRenderer) {
            [renderer drawWithFrameData:frameData transientState:state];
        }
    }];

    const NSUInteger numberOfDraws = frameData.debugInfo.numberOfRecordedDraws - before;

    if (numberOfDraws) {
        iTermMetalRendererTransientState *state = [frameData transientStateForRenderer:renderer];
        [self saveRenderOutputForDebuggingIfNeeded:frameData tState:state];
    }
}

- (void)drawCellRenderer:(id<iTermMetalCellRenderer>)renderer
               frameData:(iTermMetalFrameData *)frameData
                    stat:(iTermMetalFrameDataStat)stat {
    if (renderer.rendererDisabled) {
        return;
    }

    const NSUInteger before = frameData.debugInfo.numberOfRecordedDraws;
    [frameData measureTimeForStat:stat ofBlock:^{
        iTermMetalCellRendererTransientState *state = [frameData transientStateForRenderer:renderer];
        state.sequenceNumber = frameData.numberOfRenderersDrawn;
        frameData.numberOfRenderersDrawn = frameData.numberOfRenderersDrawn + 1;
        if (state != nil && !state.skipRenderer) {
            [renderer drawWithFrameData:frameData transientState:state];
        }
    }];

    const NSUInteger numberOfDraws = frameData.debugInfo.numberOfRecordedDraws - before;
    if (numberOfDraws) {
        iTermMetalCellRendererTransientState *state = [frameData transientStateForRenderer:renderer];
        [self saveRenderOutputForDebuggingIfNeeded:frameData tState:state];
    }
}

- (void)saveRenderOutputForDebuggingIfNeeded:(iTermMetalFrameData *)frameData
                                      tState:(iTermMetalRendererTransientState *)state {
    if (frameData.debugInfo && frameData.debugRealRenderPassDescriptor) {
        [frameData.renderEncoder endEncoding];

        id<MTLBuffer> pixelBuffer = [self bufferWithContentsOfDestinationTextureInFrameData:frameData
                                                                                      label:NSStringFromClass([state class])];
        iTermMetalDebugInfo *debugInfo = frameData.debugInfo;
        CGSize size = CGSizeMake(frameData.viewportSize.x, frameData.viewportSize.y);
        // The BGRA->RGBA swap and the 8-bit debug image both assume BGRA8. For the
        // fp16 (HDR cursor) framebuffer there is no correct 8-bit interpretation, so
        // skip the render-output image rather than corrupt/garble it. Debug-only.
        const BOOL isFP16 = (frameData.destinationTexture.pixelFormat == MTLPixelFormatRGBA16Float);
        [frameData.commandBuffer addCompletedHandler:^(id<MTLCommandBuffer> _Nonnull commandBuffer) {
            void (^block)(void) = ^{
                if (isFP16) {
                    DLog(@"Skipping debug render-output image for fp16 framebuffer (HDR cursor)");
                    return;
                }
                NSMutableData *data = [NSMutableData dataWithBytes:pixelBuffer.contents length:pixelBuffer.length];
                [self convertBGRAToRGBA:data];
                [debugInfo addRenderOutputData:data size:size transientState:state];
            };
#if ENABLE_PRIVATE_QUEUE
            dispatch_async(self->_queue, block);
#else
            dispatch_async(dispatch_get_main_queue(), block);
#endif
        }];

        [self updateRenderEncoderForCurrentPass:frameData
                                          label:@"Save output for debugging"];
    }
}

- (void)updateRenderEncoderForCurrentPass:(iTermMetalFrameData *)frameData
                                    label:(NSString *)label {
    const int pass = frameData.currentPass;

    BOOL useTemporaryTexture;
    if (iTermTextIsMonochrome()) {
        useTemporaryTexture = NO;
    } else {
        useTemporaryTexture = YES;
    }
    
    NSArray<MTLRenderPassDescriptor *> *descriptors;
    iTermMetalFrameDataStat stats[3] = {
        iTermMetalFrameDataStatPqEnqueueDrawCreateFirstRenderEncoder,
        iTermMetalFrameDataStatPqEnqueueDrawCreateSecondRenderEncoder,
        iTermMetalFrameDataStatPqEnqueueDrawCreateThirdRenderEncoder,
    };
    if (useTemporaryTexture) {
        assert(pass >= 0 && pass <= 2);

        descriptors =
            @[ frameData.intermediateRenderPassDescriptor ?: frameData.temporaryRenderPassDescriptor,
               frameData.temporaryRenderPassDescriptor,
               frameData.renderPassDescriptor ];
    } else {
        // No temporary texture. Pass 2 is still valid for deferred drawable copy.
        assert(pass >= 0 && pass <= 2);
        descriptors =
        @[ frameData.intermediateRenderPassDescriptor ?: frameData.renderPassDescriptor,
           frameData.renderPassDescriptor,
           frameData.renderPassDescriptor ];
    }

    [frameData updateRenderEncoderWithRenderPassDescriptor:descriptors[pass]
                                                      stat:stats[pass]
                                                     label:label];
    frameData.destinationTexture = [descriptors[pass].colorAttachments[0] texture];
}

// Where the cursor guide goes in this frame. See iTermCursorGuidePlacement.
- (iTermCursorGuidePlacement)cursorGuidePlacementWithFrameData:(iTermMetalFrameData *)frameData {
    iTermMetalCursorInfo *cursorInfo = [frameData.perFrameState metalDriverCursorInfo];
    return [iTermCursorGuideLayering placementWithGuideBelowText:frameData.perFrameState.shouldDrawCursorGuideBelowText
                                                      cursorType:cursorInfo.type
                                                       frameOnly:cursorInfo.frameOnly
                                                         visible:cursorInfo.cursorVisible
                                                        password:cursorInfo.password
                                                        copyMode:cursorInfo.copyMode];
}

// Draws the part of the cursor guide inside the filled block cursor's frame, before the cursor,
// or the rest of it, after the text. Together the two calls draw the whole guide once. Without
// a block cursor to draw, the whole guide is drawn after the text.
- (void)drawCursorGuideWithFrameData:(iTermMetalFrameData *)frameData
                   insideBlockCursor:(BOOL)insideBlockCursor {
    iTermCursorGuideRendererTransientState *guideState = [frameData transientStateForRenderer:_cursorGuideRenderer];
    if (!guideState) {
        return;
    }
    iTermCursorRendererTransientState *cursorState = [frameData transientStateForRenderer:_blockCursorRenderer];
    if (!cursorState) {
        if (!insideBlockCursor) {
            [self drawCellRenderer:_cursorGuideRenderer
                         frameData:frameData
                              stat:iTermMetalFrameDataStatPqEnqueueDrawCursorGuide];
        }
        return;
    }
    const CGRect cursorFrame = [_blockCursorRenderer viewportFrameWithTransientState:cursorState];
    const CGSize viewportSize = CGSizeMake(cursorState.configuration.viewportSize.x,
                                           cursorState.configuration.viewportSize.y);
    MTLScissorRect rects[iTermCursorGuideMaximumScissorRects];
    int count;
    if (insideBlockCursor) {
        rects[0] = [iTermCursorGuideLayering scissorRectInsideRect:cursorFrame viewportSize:viewportSize];
        count = (rects[0].width > 0 && rects[0].height > 0) ? 1 : 0;
    } else {
        count = (int)[iTermCursorGuideLayering getScissorRectsOutsideRect:cursorFrame
                                                             viewportSize:viewportSize
                                                                   result:rects];
    }
    if (count == 0) {
        return;
    }
    [guideState setScissorRects:rects count:count];
    [self drawCellRenderer:_cursorGuideRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawCursorGuide];
    [guideState setScissorRects:NULL count:0];
}

- (void)drawCursorBeforeTextWithFrameData:(iTermMetalFrameData *)frameData {
    iTermMetalCursorInfo *cursorInfo = [frameData.perFrameState metalDriverCursorInfo];

    if (!cursorInfo.copyMode && !cursorInfo.password && cursorInfo.cursorVisible) {
        switch (cursorInfo.type) {
            case CURSOR_UNDERLINE:
                [self drawCellRenderer:_underlineCursorRenderer
                             frameData:frameData
                                  stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
                break;
            case CURSOR_BOX:
                // This is a necessary departure from how the cursor is drawn in the legacy renderer.
                // The legacy renderer draws the character over the cursor, but that is way too
                // expensive to do here so instead we draw the cursor before the character and
                // modify the character's color for a single draw.
                if (!cursorInfo.frameOnly) {
                    [self drawBlockCursorWithKittyImagesWithFrameData:frameData];
                }
                break;
            case CURSOR_VERTICAL:
                [self drawCellRenderer:_barCursorRenderer
                             frameData:frameData
                                  stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
                break;
            case CURSOR_DEFAULT:
                break;
        }
    }
}

// Draws the block cursor and the kitty images that kitty stacks over it. See
// -[iTermKittyImageRenderer drawBlockCursorWithFrameData:...]. Without kitty images it only
// draws the cursor.
- (void)drawBlockCursorWithKittyImagesWithFrameData:(iTermMetalFrameData *)frameData {
    iTermCursorRendererTransientState *cursorState = [frameData transientStateForRenderer:_blockCursorRenderer];
    if (!_kittyImageRenderer || !cursorState || frameData.perFrameState.kittyImageDraws.count == 0) {
        [self drawCellRenderer:_blockCursorRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
        return;
    }
    iTermKittyImageRendererTransientState *imageState = [frameData transientStateForRenderer:_kittyImageRenderer];
    const vector_float4 cellBackground = [frameData.perFrameState metalDriverCursorInfo].backgroundColor;
    const vector_float4 defaultBackground = frameData.perFrameState.processedDefaultBackgroundColor;
    const CGFloat cellComponents[4] = { cellBackground.x, cellBackground.y, cellBackground.z, cellBackground.w };
    const CGFloat defaultComponents[4] = {
        defaultBackground.x, defaultBackground.y, defaultBackground.z, defaultBackground.w
    };
    cursorState.fadeBackground = [iTermKittyCursorLayering fadeBackgroundForCellBackground:cellComponents
                                                                         defaultBackground:defaultComponents
                                                                                colorSpace:cursorState.configuration.colorSpace];
    [_kittyImageRenderer drawBlockCursorWithFrameData:frameData
                                       cursorRenderer:_blockCursorRenderer
                                          cursorState:cursorState
                                           imageState:imageState.skipRenderer ? nil : imageState
                                           drawCursor:^{
        [self drawCellRenderer:self->_blockCursorRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
    }];
}

// kitty draws the images with z of 0 or more over every cursor shape. The hollow box of an
// unfocused window and the cursor shadows are normally drawn after those images; when such an
// image reaches them they are drawn here, before the images, instead. Returns whether they were.
- (BOOL)drawCursorPartsUnderKittyImagesOverTextWithFrameData:(iTermMetalFrameData *)frameData {
    if (!_kittyImageRenderer || frameData.perFrameState.kittyImageDraws.count == 0) {
        return NO;
    }
    iTermMetalCursorInfo *cursorInfo = [frameData.perFrameState metalDriverCursorInfo];
    const iTermCursorPartDrawnAfterText partAfterText =
        [iTermKittyCursorLayering partDrawnAfterTextForCursorType:cursorInfo.type
                                                        frameOnly:cursorInfo.frameOnly
                                                           shadow:cursorInfo.cursorShadow
                                                          visible:cursorInfo.cursorVisible
                                                         password:cursorInfo.password
                                                         copyMode:cursorInfo.copyMode];
    iTermCursorRenderer *renderer = nil;
    switch (partAfterText) {
        case iTermCursorPartDrawnAfterTextNone:
            return NO;
        case iTermCursorPartDrawnAfterTextHollowBox:
            renderer = _frameCursorRenderer;
            break;
        case iTermCursorPartDrawnAfterTextHorizontalShadow:
            renderer = _horizontalShadowCursorRenderer;
            break;
        case iTermCursorPartDrawnAfterTextVerticalShadow:
            renderer = _verticalShadowCursorRenderer;
            break;
    }
    iTermCursorRendererTransientState *cursorState = [frameData transientStateForRenderer:renderer];
    iTermKittyImageRendererTransientState *imageState = [frameData transientStateForRenderer:_kittyImageRenderer];
    if (!cursorState || !imageState || imageState.skipRenderer) {
        return NO;
    }
    if (![_kittyImageRenderer shouldDrawCursorPart:[iTermKittyCursorLayering kittyCursorPartForPartDrawnAfterText:partAfterText]
                                      withRenderer:renderer
                                       cursorState:cursorState
                               beforeImagesInState:imageState]) {
        return NO;
    }
    [self drawCellRenderer:renderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
    return YES;
}

// `partsDrawnUnderImages` says whether the hollow box or the shadow was already drawn by
// -drawCursorPartsUnderKittyImagesOverTextWithFrameData:.
- (void)drawCursorAfterTextWithFrameData:(iTermMetalFrameData *)frameData
                   partsDrawnUnderImages:(BOOL)partsDrawnUnderImages {
    iTermMetalCursorInfo *cursorInfo = [frameData.perFrameState metalDriverCursorInfo];

    if (cursorInfo.copyMode) {
        [self drawCellRenderer:_copyModeCursorRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
    }
    if (cursorInfo.cursorVisible) {
        if (cursorInfo.password) {
            [self drawCellRenderer:_keyCursorRenderer
                         frameData:frameData
                              stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
        } else if (!partsDrawnUnderImages) {
            switch (cursorInfo.type) {
                case CURSOR_UNDERLINE:
                    if (cursorInfo.cursorShadow) {
                        [self drawCellRenderer:_horizontalShadowCursorRenderer frameData:frameData stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
                    }
                    break;
                case CURSOR_VERTICAL:
                    if (cursorInfo.cursorShadow) {
                        [self drawCellRenderer:_verticalShadowCursorRenderer frameData:frameData stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
                    }
                    break;
                case CURSOR_BOX:
                    if (cursorInfo.frameOnly) {
                        [self drawCellRenderer:_frameCursorRenderer
                                     frameData:frameData
                                          stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
                    }
                    break;
                case CURSOR_DEFAULT:
                    break;
            }
        }
    }
    if (frameData.perFrameState.imeInfo) {
        [self drawCellRenderer:_imeCursorRenderer
                     frameData:frameData
                          stat:iTermMetalFrameDataStatPqEnqueueDrawCursor];
    }
}

- (void)drawContentBehindTextWithFrameData:(iTermMetalFrameData *)frameData {
    [self drawRenderer:_backgroundImageRenderer
             frameData:frameData
                  stat:iTermMetalFrameDataStatPqEnqueueDrawBackgroundImage];

    [self drawCellRenderer:_marginRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawMargin];

    if (frameData.perFrameState.kittyImageDraws.count) {
        _backgroundColorRenderer.mode = iTermBackgroundColorRendererModeDefaultOnly;
        [self drawCellRenderer:_backgroundColorRenderer
                    frameData:frameData
                         stat:iTermMetalFrameDataStatPqEnqueueDrawBackgroundColor];
        _backgroundColorRenderer.mode = iTermBackgroundColorRendererModeNondefaultOnly;
    } else {
        _backgroundColorRenderer.mode = iTermBackgroundColorRendererModeAll;
    }
    _kittyImageRenderer.layer = iTermKittyImageLayerBelowCellBackgrounds;
    [self drawCellRenderer:_kittyImageRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawImage];

     [self drawCellRenderer:_backgroundColorRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawBackgroundColor];

    _kittyImageRenderer.layer = iTermKittyImageLayerUnderText;
    [self drawCellRenderer:_kittyImageRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawImage];

    [self drawRenderer:_badgeRenderer
             frameData:frameData
                  stat:iTermMetalFrameDataStatPqEnqueueBadge];

    [self drawCellRenderer:_broadcastStripesRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueBroadcastStripes];

    switch ([self cursorGuidePlacementWithFrameData:frameData]) {
        case iTermCursorGuidePlacementBelowText:
            [self drawCellRenderer:_cursorGuideRenderer
                         frameData:frameData
                              stat:iTermMetalFrameDataStatPqEnqueueDrawCursorGuide];
            break;
        case iTermCursorGuidePlacementAboveText:
            break;
        case iTermCursorGuidePlacementAboveTextAroundBlockCursor:
            [self drawCursorGuideWithFrameData:frameData insideBlockCursor:YES];
            break;
    }

    [self drawCursorBeforeTextWithFrameData:frameData];

    if (!iTermTextIsMonochrome()) {
        // This is weird but intentional! We draw the offscreen background twice. The first one gets
        // encoded into the background that the second one samples for subpixel AA. Exactly the
        // same renderer is used both times.
        [self drawRenderer:_offscreenCommandLineBackgroundRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueDrawOffscreenCommandLineBgPre];
    }
    
    if (frameData.intermediateRenderPassDescriptor) {
        [frameData measureTimeForStat:iTermMetalFrameDataStatPqEnqueueDrawEndEncodingToIntermediateTexture ofBlock:^{
            [frameData.renderEncoder endEncoding];
        }];
    }
}

// This is horribly slow but it's only for debug capturing a frame.
- (void)convertBGRAToRGBA:(NSMutableData *)data {
    NSUInteger length = data.length;
    unsigned char *bytes = (unsigned char *)data.mutableBytes;
    for (NSUInteger i = 0; i < length; i += 4) {
        const unsigned char b = bytes[i];
        const unsigned char r = bytes[i + 2];
        bytes[i] = r;
        bytes[i + 2] = b;
    }
}

- (BOOL)deferredRequestCurrentDrawableWithCommandBuffer:(id<MTLCommandBuffer>)commandBuffer
                                              frameData:(iTermMetalFrameData *)frameData {
    __block BOOL shouldCopyToDrawable = NO;
    [frameData measureTimeForStat:iTermMetalFrameDataStatPqBlockOnSynchronousGetDrawable ofBlock:^{
        // Get a drawable and then copy to it.
        if (!self.waitingOnSynchronousDraw && frameData.drawableAcquisitionHelper) {
            // Acquire drawable directly on private queue using the helper that was
            // created on the main thread. The helper captures iTermMetalLayerBox
            // (thread-safe) and doesn't touch NSView.
            __block id<CAMetalDrawable> drawable = nil;
            __block id<MTLTexture> texture = nil;
            __block MTLRenderPassDescriptor *renderPassDescriptor = nil;
            [frameData measureTimeForStat:iTermMetalFrameDataStatMtGetCurrentDrawable ofBlock:^{
                drawable = [frameData.drawableAcquisitionHelper acquireDrawable];
                DLog(@"%p DEFERRED PATH (private queue): got drawable %@ for frame %@", self, drawable, @(frameData.frameNumber));
                if (drawable) {
                    texture = drawable.texture;
                    // Create render pass descriptor directly.
                    // clearColor doesn't matter since we do a full copy to the drawable.
                    renderPassDescriptor = [MTLRenderPassDescriptor renderPassDescriptor];
                    renderPassDescriptor.colorAttachments[0].texture = texture;
                    renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadActionClear;
                    renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
                }
            }];
            frameData.destinationDrawable = drawable;
            frameData.destinationTexture = texture;
            frameData.destinationTexture.label = @"Drawable destination";
            frameData.renderPassDescriptor = renderPassDescriptor;
        }
        if (frameData.destinationTexture == nil) {
            DLog(@"  abort: failed to get drawable or RPD %@", frameData);
            [self rescheduleAfterFailure];
            [frameData.renderEncoder endEncoding];
            [commandBuffer commit];
            [self didComplete:NO withFrameData:frameData];
        } else {
            DLog(@"Continuing on %@", frameData);
            shouldCopyToDrawable = YES;
        }
    }];
    return shouldCopyToDrawable;
}

- (void)finishDrawingWithCommandBuffer:(id<MTLCommandBuffer>)commandBuffer
                             frameData:(iTermMetalFrameData *)frameData {
    DLog(@"Finish drawing frameData %@", frameData);
    BOOL shouldCopyToDrawable = YES;

    if (iTermTextIsMonochromeOnMojave()) {
        shouldCopyToDrawable = NO;
    }

    if (frameData.deferCurrentDrawable) {
        if ([self deferredRequestCurrentDrawableWithCommandBuffer:commandBuffer frameData:frameData]) {
            shouldCopyToDrawable = YES;
        }
        if (frameData.destinationTexture == nil) {
            DLog(@"nil texture %@", frameData);
            return;
        }
    }

    if (shouldCopyToDrawable) {
        // Copy to the drawable
        DLog(@"  Copy to drawable %@", frameData);
        frameData.currentPass = 2;
        [frameData.renderEncoder endEncoding];

        [self updateRenderEncoderForCurrentPass:frameData label:@"Copy to drawable"];
        [self drawRenderer:_copyToDrawableRenderer
                 frameData:frameData
                      stat:iTermMetalFrameDataStatPqEnqueueCopyToDrawable];
    }
    [frameData measureTimeForStat:iTermMetalFrameDataStatPqEnqueueDrawEndEncodingToDrawable ofBlock:^{
        DLog(@"  endEncoding %@", frameData);
        [frameData.renderEncoder endEncoding];
    }];

    if (frameData.debugInfo) {
        DLog(@"  Copy offscreen texture to drawable %@", frameData);
        [self copyOffscreenTextureToDrawableInFrameData:frameData];
    }
    [frameData measureTimeForStat:iTermMetalFrameDataStatPqEnqueueDrawPresentAndCommit ofBlock:^{
        if (!frameData.useSynchronizedDrawing && frameData.destinationDrawable) {
            DLog(@"  presentDrawable %@", frameData);
            [commandBuffer presentDrawable:frameData.destinationDrawable];
        }

#if ENABLE_STATS
        iTermPreciseTimerStatsStartTimer(&frameData.stats[iTermMetalFrameDataStatGpuScheduleWait]);

        iTermPreciseTimerStats *scheduleWaitStat = &frameData.stats[iTermMetalFrameDataStatGpuScheduleWait];
        iTermHistogram *scheduleWaitHist = frameData.statHistograms[iTermMetalFrameDataStatGpuScheduleWait];
        void (^scheduledBlock)(void) = [^{
            const double duration = iTermPreciseTimerStatsMeasureAndRecordTimer(scheduleWaitStat);
            [scheduleWaitHist addValue:duration * 1000];
            DLog(@"did schedule %@", frameData);
            [frameData class];  // force a reference to frameData to be kept
        } copy];
        [commandBuffer addScheduledHandler:^(id<MTLCommandBuffer> _Nonnull commandBuffer) {
            dispatch_async(self->_queue, scheduledBlock);
        }];
#endif
        __block BOOL completed = NO;
        void (^completedBlock)(void) = [^{
            completed = [self didComplete:completed withFrameData:frameData];
        } copy];

        [commandBuffer addCompletedHandler:^(id<MTLCommandBuffer> _Nonnull buffer) {
#if ENABLE_PRIVATE_QUEUE
            [frameData dispatchToQueue:self->_queue forCompletion:completedBlock];
#else
            [frameData dispatchToQueue:dispatch_get_main_queue() forCompletion:completedBlock];
#endif
        }];

        if (frameData.useSynchronizedDrawing && frameData.destinationDrawable) {
            id<CAMetalDrawable> drawable = frameData.destinationDrawable;
            iTermDrawableAcquisitionHelper *helper = frameData.drawableAcquisitionHelper;
            [commandBuffer addScheduledHandler:^(id<MTLCommandBuffer> _Nonnull buffer) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    // Validate that the layer context (size, scale, etc.) hasn't changed
                    // since we acquired the drawable. If it has, skip presentation to avoid
                    // presenting a mismatched drawable.
                    if ([helper isContextStillValid]) {
                        [drawable present];
                    } else {
                        DLog(@"Skipping presentation - layer context changed since drawable acquisition");
                    }
                });
            }];
        }

        iTermMetalResourceRecorder *recorder = frameData.resourceRecorder;
        if (recorder) {
            // Never hold on to a drawable's texture: that would keep the drawable out of the
            // layer's pool.
            id<MTLTexture> drawableTexture = frameData.destinationDrawable.texture;
            if (drawableTexture) {
                [recorder removeResource:drawableTexture];
            }
            NSArray<id<MTLResource>> *resources = recorder.allResources;
            @synchronized(self) {
                self->_keepWarmResources = resources;
            }
        } else {
            // The setting is off. Drop any resources recorded while it was on so they (e.g., the
            // textures of since-deleted inline images) aren't kept alive indefinitely.
            @synchronized(self) {
                self->_keepWarmResources = nil;
            }
        }
        DLog(@"  commit %@", frameData);
        [commandBuffer commit];
    }];
}

- (BOOL)didComplete:(BOOL)completed withFrameData:(iTermMetalFrameData *)frameData {
    DLog(@"did complete (completed=%@) %@", @(completed), frameData);
    if (!completed) {
        if (_captureNextFrame && frameData.destinationTexture) {
            _capturedTexture = frameData.destinationTexture;
            _captureNextFrame = NO;
        }
        DLog(@"first time completed %@", frameData);
        if (frameData.debugInfo) {
            DLog(@"have debug info %@", frameData);
            if (frameData.captureDescriptor) {
                MTLCaptureManager* captureManager = [MTLCaptureManager sharedCaptureManager];
                [captureManager stopCapture];
                [frameData.debugInfo addMetalCapture:frameData.captureDescriptor.outputURL];
            }
            NSData *archive = [frameData.debugInfo newArchive];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.dataSource metalDriverDidProduceDebugInfo:archive];
            });
        }

        completed = YES;
        [self complete:frameData];
        [self scheduleDrawIfNeededInView:frameData.view];

        __weak __typeof(self) weakSelf = self;
        [weakSelf dispatchAsyncToMainQueue:^{
            if (!self->_imageRenderer.rendererDisabled) {
                iTermImageRendererTransientState *tState = [frameData transientStateForRenderer:self->_imageRenderer];
                [weakSelf.dataSource metalDidFindImages:tState.foundImageUniqueIdentifiers
                                          missingImages:tState.missingImageUniqueIdentifiers
                                          animatedLines:tState.animatedLines];
            }
            [weakSelf.dataSource metalDriverDidDrawFrame:frameData.perFrameState];
        }];
    }
    return completed;
}

#pragma mark - Drawing Helpers

- (void)complete:(iTermMetalFrameData *)frameData {
    DLog(@"  in complete: for %@", frameData);

    if (!_textRenderer.rendererDisabled) {
        // Unlock indices and free up the stage texture.
        iTermTextRendererTransientState *textState = [frameData transientStateForRenderer:_textRenderer];
        [textState didComplete];
    }
    if (!_offscreenCommandLineTextRenderer.rendererDisabled) {
        iTermTextRendererTransientState *textState = [frameData transientStateForRenderer:_offscreenCommandLineTextRenderer];
        [textState didComplete];
    }
    DLog(@"  Recording final stats");

#if ENABLE_STATS
    [frameData didCompleteWithAggregateStats:_stats
                                  histograms:_statHistograms
                                       owner:_identifier
                                  additional:frameData.perFrameState.statisticsString];
#else
    [frameData didCompleteWithAggregateStats:nil
                                  histograms:nil
                                       owner:_identifier
                                  additional:@""];
#endif

    @synchronized(self) {
        frameData.status = @"retired";
        [_currentFrames removeObject:frameData];
    }
    [self dispatchAsyncToPrivateQueue:^{
        [self scheduleDrawIfNeededInView:frameData.view];
    }];

    if (frameData.group) {
        DLog(@"finished draw with group of frame %@", frameData);
        dispatch_group_leave(frameData.group);
    }
}

#pragma mark - Miscellaneous Utility Methods

- (NSArray<id<iTermMetalCellRenderer>> *)cellRenderers {
    return [@[ _marginRenderer,
               _textRenderer,
               _offscreenCommandLineBackgroundColorRenderer,
               _offscreenCommandLineTextRenderer,
               _backgroundColorRenderer,
               _broadcastStripesRenderer,
               _arrowStyleMarkRenderer,
               _lineStyleMarkRenderer,
               _cursorGuideRenderer,
               _highlightRowRenderer,
               _imageRenderer,
               _underlineCursorRenderer,
               _barCursorRenderer,
               _horizontalShadowCursorRenderer,
               _verticalShadowCursorRenderer,
               _imeCursorRenderer,
               _blockCursorRenderer,
               _frameCursorRenderer,
               _copyModeCursorRenderer,
               _keyCursorRenderer,
               _timestampsRenderer,
               _blockRenderer,
               _pillBackgroundRenderer ?: [NSNull null],
               _terminalButtonRenderer ?: [NSNull null],
               _rectangleRenderer,
               _underlineRenderer,
               _kittyImageRenderer] arrayByRemovingNulls];
}

- (NSArray<id<iTermMetalRenderer>> *)nonCellRenderers {
    // Always include _copyToDrawableRenderer for deferred drawable support.
    return @[ _backgroundImageRenderer,
              _offscreenCommandLineBackgroundRenderer,
              _badgeRenderer,
              _copyBackgroundRenderer,
              _underlineCompositeRenderer,
              _indicatorRenderer,
              _flashRenderer,
              _copyToDrawableRenderer ];
}

- (void)scheduleDrawIfNeededInView:(iTermMetalView *)view {
    const NSTimeInterval duration = self.needsDrawAfterDuration;
    if (duration < INFINITY) {
        void (^block)(void) = ^{
            if (self.needsDrawAfterDuration < INFINITY) {
                self.needsDrawAfterDuration = INFINITY;
                DLog(@"Calling setNeedsDisplay because of needsDraw");
                [view setNeedsDisplay:YES];
            }
        };
        DLog(@"Schedule redraw after %f ms", duration * 1000);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(duration * NSEC_PER_SEC)),
                       dispatch_get_main_queue(),
                       block);
    }
}

- (void)dispatchAsyncToPrivateQueue:(void (^)(void))block {
#if ENABLE_PRIVATE_QUEUE
    dispatch_async(_queue, block);
#else
    block();
#endif
}

- (void)dispatchAsyncToMainQueue:(void (^)(void))block {
#if ENABLE_PRIVATE_QUEUE
    dispatch_async(dispatch_get_main_queue(), block);
#else
    block();
#endif
}

@end
