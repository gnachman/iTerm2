//
//  KittyPlaceholderSourceCropTests.m
//  ModernTests
//
//  A Kitty Unicode-placeholder placement with a source crop (x, y, w, h) must
//  draw only the cropped part of the image. Two bugs broke this:
//  - The crop's origin was subtracted instead of added when converting a cell's
//    source rect to the bottom-up coordinates the source frame uses, so a crop
//    of the top-left quadrant sampled below the image and drew nothing.
//  - A cell in the letterbox padding around the image sampled outside the crop,
//    so the neighboring part of the image bled into it.
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>

#import "iTermTextDrawingHelper.h"
#import "iTermMetalCellRenderer.h"
#import "iTermTexturePool.h"
#import "VT100Screen.h"
#import "VT100ScreenConfiguration.h"
#import "VT100ScreenMutableState+TerminalDelegate.h"

// The Swift-generated header is not available to the Objective-C tests.
@interface iTermKittyImageCommand : NSObject
- (instancetype)initWithAPCString:(NSString *)string;
@end

@interface iTermKittyPlaceholderDrawIndex : NSObject
- (instancetype)initWithDraws:(NSArray<iTermKittyImageDraw *> *)draws;
- (iTermKittyImageDraw *)drawForImageID:(unsigned int)imageID placementID:(unsigned int)placementID;
@end

@interface iTermKittyImageRun : NSObject
- (instancetype)initWithDraw:(iTermKittyImageDraw *)draw sourceCoord:(VT100GridCoord)source destCoord:(VT100GridCoord)dest;
- (BOOL)extendWithDraw:(iTermKittyImageDraw *)draw sourceCoord:(VT100GridCoord)source destCoord:(VT100GridCoord)dest;
@end

@interface iTermKittyImageRenderer : NSObject<iTermMetalCellRenderer>
- (instancetype)initWithDevice:(id<MTLDevice>)device;
// The layer drawn next: 0 below the cells' backgrounds, 1 under the text, 2 over the text.
@property (nonatomic) NSInteger layer;
@end

@interface iTermKittyImageRendererTransientState : iTermMetalCellRendererTransientState
- (void)addDraw:(iTermKittyImageDraw *)draw;
- (void)addRuns:(NSArray<iTermKittyImageRun *> *)runs;
@property (nonatomic) NSRect visibleRect;
@end

@interface iTermMetalView : NSView
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device;
@end

@interface KittyPlaceholderSourceCropTests : XCTestCase
@end

@implementation KittyPlaceholderSourceCropTests

// A 64x64 image cropped to a 32x32 quadrant shown in a 4x2 cell placement with
// 8x17 cells. The 32x34 placement is taller than the square crop, so the crop
// is scaled to 32x32 with one point of padding above and below.
static const NSSize kCellSize = { 8, 17 };

static iTermKittyPlaceholderDrawInstructions Instructions(NSRect sourceFrame, int x, int y) {
    return iTermKittyPlaceholderDrawInstructionsCreateForSourceFrame(sourceFrame,
                                                                     VT100GridSizeMake(4, 2),
                                                                     kCellSize,
                                                                     VT100GridCoordMake(x, y),
                                                                     NSMakePoint(100, 200),
                                                                     0);
}

- (void)assertRect:(NSRect)actual equals:(NSRect)expected {
    XCTAssertEqualWithAccuracy(actual.origin.x, expected.origin.x, 0.001, @"%@ vs %@", NSStringFromRect(actual), NSStringFromRect(expected));
    XCTAssertEqualWithAccuracy(actual.origin.y, expected.origin.y, 0.001, @"%@ vs %@", NSStringFromRect(actual), NSStringFromRect(expected));
    XCTAssertEqualWithAccuracy(actual.size.width, expected.size.width, 0.001, @"%@ vs %@", NSStringFromRect(actual), NSStringFromRect(expected));
    XCTAssertEqualWithAccuracy(actual.size.height, expected.size.height, 0.001, @"%@ vs %@", NSStringFromRect(actual), NSStringFromRect(expected));
}

// Kitty crop x=0,y=0,w=32,h=32 is the top-left quadrant, which is (0, 32, 32, 32)
// with the origin at the bottom.
- (void)testTopLeftQuadrantCropSamplesInsideTheCrop {
    const NSRect frame = NSMakeRect(0, 32, 32, 32);
    iTermKittyPlaceholderDrawInstructions top = Instructions(frame, 1, 0);
    XCTAssertTrue(top.valid);
    [self assertRect:top.sourceRect equals:NSMakeRect(8, 48, 8, 16)];
    // The point of padding at the top of the cell stays empty.
    [self assertRect:top.destRect equals:NSMakeRect(0, 0, 8, 16)];

    iTermKittyPlaceholderDrawInstructions bottom = Instructions(frame, 1, 1);
    XCTAssertTrue(bottom.valid);
    [self assertRect:bottom.sourceRect equals:NSMakeRect(8, 32, 8, 16)];
    [self assertRect:bottom.destRect equals:NSMakeRect(0, 1, 8, 16)];
}

// Kitty crop x=32,y=32,w=32,h=32 is the bottom-right quadrant, which is
// (32, 0, 32, 32) with the origin at the bottom. The top row must not sample
// above y=32, which is the top-right quadrant.
- (void)testBottomRightQuadrantCropDoesNotBleed {
    const NSRect frame = NSMakeRect(32, 0, 32, 32);
    iTermKittyPlaceholderDrawInstructions top = Instructions(frame, 0, 0);
    XCTAssertTrue(top.valid);
    [self assertRect:top.sourceRect equals:NSMakeRect(32, 16, 8, 16)];
    [self assertRect:top.destRect equals:NSMakeRect(0, 0, 8, 16)];

    iTermKittyPlaceholderDrawInstructions bottom = Instructions(frame, 3, 1);
    XCTAssertTrue(bottom.valid);
    [self assertRect:bottom.sourceRect equals:NSMakeRect(56, 0, 8, 16)];
    [self assertRect:bottom.destRect equals:NSMakeRect(0, 1, 8, 16)];
}

// A wide crop in a tall placement leaves whole rows of padding, which draw
// nothing rather than a neighboring part of the image.
- (void)testCellEntirelyInPaddingIsInvalid {
    const NSRect frame = NSMakeRect(0, 32, 64, 8);
    iTermKittyPlaceholderDrawInstructions instructions =
        iTermKittyPlaceholderDrawInstructionsCreateForSourceFrame(frame,
                                                                  VT100GridSizeMake(4, 4),
                                                                  kCellSize,
                                                                  VT100GridCoordMake(0, 0),
                                                                  NSZeroPoint,
                                                                  0);
    XCTAssertFalse(instructions.valid);
}

- (NSRect)destinationInView:(iTermKittyPlaceholderDrawInstructions)instructions {
    return NSMakeRect(instructions.translation.x + NSMinX(instructions.destRect),
                      instructions.translation.y - NSMaxY(instructions.destRect),
                      NSWidth(instructions.destRect),
                      NSHeight(instructions.destRect));
}

- (void)assertSpan:(VT100GridSize)size at:(VT100GridCoord)origin matchesCellsInFrame:(NSRect)frame {
    const VT100GridSize placement = VT100GridSizeMake(4, 4);
    const NSPoint point = NSMakePoint(100, 200);
    const CGFloat offset = 2.5;
    NSRect source = NSZeroRect;
    NSRect destination = NSZeroRect;
    for (int y = 0; y < size.height; y++) {
        for (int x = 0; x < size.width; x++) {
            const iTermKittyPlaceholderDrawInstructions cell =
                iTermKittyPlaceholderDrawInstructionsCreateForSourceFrame(
                    frame, placement, kCellSize, VT100GridCoordMake(origin.x + x, origin.y + y),
                    NSMakePoint(point.x + x * kCellSize.width, point.y + y * kCellSize.height), offset);
            if (cell.valid) {
                source = NSUnionRect(source, cell.sourceRect);
                destination = NSUnionRect(destination, [self destinationInView:cell]);
            }
        }
    }
    const iTermKittyPlaceholderDrawInstructions span =
        iTermKittyPlaceholderDrawInstructionsForSpan(frame, placement, kCellSize, origin, size, point, offset);
    XCTAssertEqual(span.valid, !NSIsEmptyRect(source));
    if (span.valid) {
        [self assertRect:span.sourceRect equals:source];
        [self assertRect:[self destinationInView:span] equals:destination];
    }
}

- (void)testSpansMatchSingleCells {
    const NSRect frames[] = { NSMakeRect(0, 0, 64, 136),  // No padding.
                              NSMakeRect(9, 13, 55, 17),  // Padding above and below.
                              NSMakeRect(12, 7, 9, 73) }; // Padding on either side.
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            for (int h = 1; y + h <= 4; h++) {
                for (int w = 1; x + w <= 4; w++) {
                    for (int i = 0; i < 3; i++) {
                        [self assertSpan:VT100GridSizeMake(w, h) at:VT100GridCoordMake(x, y) matchesCellsInFrame:frames[i]];
                    }
                }
            }
        }
    }
}

- (void)testTextBetweenSpansStaysUncovered {
    const NSRect frame = NSMakeRect(10, 20, 40, 17);
    const VT100GridSize placement = VT100GridSizeMake(5, 1);
    const VT100GridSize span = VT100GridSizeMake(2, 1);
    const iTermKittyPlaceholderDrawInstructions left =
        iTermKittyPlaceholderDrawInstructionsForSpan(frame, placement, kCellSize, VT100GridCoordMake(0, 0),
                                                   span, NSMakePoint(100, 200), 0);
    const iTermKittyPlaceholderDrawInstructions right =
        iTermKittyPlaceholderDrawInstructionsForSpan(frame, placement, kCellSize, VT100GridCoordMake(3, 0),
                                                   span, NSMakePoint(124, 200), 0);
    XCTAssertTrue(left.valid);
    XCTAssertTrue(right.valid);
    [self assertRect:left.sourceRect equals:NSMakeRect(10, 20, 16, 17)];
    [self assertRect:right.sourceRect equals:NSMakeRect(34, 20, 16, 17)];
    [self assertRect:[self destinationInView:left] equals:NSMakeRect(100, 200, 16, 17)];
    [self assertRect:[self destinationInView:right] equals:NSMakeRect(124, 200, 16, 17)];
}

// A first cell with row 1 and column 0, two bare cells, and a cell that gives row 1 and column 3
// again are one run of four cells, as in kitty: the bare cells take the previous row and the next
// column, and the last cell's row and column agree with that.
- (void)testOmittedRowAndColumnContinueTheRunUntilACellAgreesAgain {
    NSString *text = @"\U0010EEEE\u030d\u0305\u0305\U0010EEEE\U0010EEEE\U0010EEEE\u030d\u0310\u0305";
    screen_char_t line[16] = { 0 };
    int width = 0;
    StringToScreenChars(text, line, line[0], line[0], &width, NO, NULL, NULL,
                        iTermUnicodeNormalizationNone, 9, NO, iTermDefaultJoinCrossCellSpacingMarks(), NULL);
    XCTAssertEqual(width, 4);
    iTermKittyPlaceholderScanner scanner;
    iTermKittyPlaceholderScannerInit(&scanner);
    for (int i = 0; i < 4; i++) {
        iTermKittyPlaceholderCell cell = { 0 };
        XCTAssertTrue(iTermKittyPlaceholderScannerAddCell(&scanner, &line[i], nil, i, &cell));
        XCTAssertEqual(cell.imageRow, 1);
        XCTAssertEqual(cell.imageColumn, i);
        XCTAssertEqual(cell.startsRun, i == 0, @"cell %d", i);
    }
}

- (NSArray<iTermKittyImageDraw *> *)drawsForCommands:(NSArray<NSString *> *)commands {
    VT100Screen *screen = [[VT100Screen alloc] init];
    __block NSArray<iTermKittyImageDraw *> *draws;
    [screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *state, id<VT100ScreenDelegate> delegate) {
        VT100MutableScreenConfiguration *config = [[VT100MutableScreenConfiguration alloc] init];
        config.cellSize = kCellSize;
        [state setConfig:config];
        for (NSString *command in commands) {
            [state terminalDidReceiveKittyImageCommand:[[iTermKittyImageCommand alloc] initWithAPCString:command]];
        }
        draws = state.kittyImageDraws;
    }];
    return draws;
}

- (void)testDrawIndexMatchesTheExactVirtualPlacementOrAnyVirtualOneForPlacementZero {
    // Images 7 and 8 share placement IDs. Image 7 has a real placement and three virtual
    // placements in draw order, the first without c and r. As in kitty, an image has one
    // placement per placement id, so the real placement has an id of its own. A placeholder
    // naming a placement id finds only the virtual placement with that id; one naming placement
    // 0 finds a virtual placement of the image, sized from the image when it has no c and r.
    NSArray *draws = [self drawsForCommands:@[ @"a=T,f=24,s=1,v=1,i=7,p=4,z=-2,C=1;/wAA",
                                               @"a=p,i=7,p=2,U=1,z=-1",
                                               @"a=p,i=7,p=1,U=1,c=4,r=2,z=0",
                                               @"a=p,i=7,p=3,U=1,c=2,r=1,z=1",
                                               @"a=T,f=24,s=1,v=1,i=8,p=1,U=1,c=2,r=1,z=2;/wAA" ]];
    XCTAssertEqual(draws.count, 5u);
    if (draws.count != 5) {
        return;
    }
    iTermKittyPlaceholderDrawIndex *index = [[iTermKittyPlaceholderDrawIndex alloc] initWithDraws:draws];
    XCTAssertEqual([index drawForImageID:7 placementID:1], draws[2]);
    XCTAssertEqual([index drawForImageID:7 placementID:2], draws[1]);
    XCTAssertEqual([index drawForImageID:7 placementID:3], draws[3]);
    XCTAssertEqual([index drawForImageID:7 placementID:0], draws[1]);
    XCTAssertNil([index drawForImageID:7 placementID:99]);
    // The real placement is never used for a placeholder.
    XCTAssertNil([index drawForImageID:7 placementID:4]);
    XCTAssertEqual([index drawForImageID:8 placementID:1], draws[4]);
    XCTAssertNil([index drawForImageID:9 placementID:1]);
}

- (void)testRunOnlyExtendsAcrossMatchingAdjacentCells {
    NSArray *draws = [self drawsForCommands:@[ @"a=T,f=24,s=1,v=1,i=1,U=1,c=4,r=2;/wAA",
                                               @"a=p,i=1,p=2,U=1,c=4,r=2,z=1" ]];
    XCTAssertEqual(draws.count, 2u);
    if (draws.count != 2) {
        return;
    }
    iTermKittyImageRun *run = [[iTermKittyImageRun alloc] initWithDraw:draws[0]
                                                           sourceCoord:VT100GridCoordMake(0, 1)
                                                             destCoord:VT100GridCoordMake(4, 5)];
    const VT100GridCoord source = VT100GridCoordMake(1, 1);
    const VT100GridCoord dest = VT100GridCoordMake(5, 5);
    XCTAssertFalse([run extendWithDraw:draws[1] sourceCoord:source destCoord:dest]);
    XCTAssertFalse([run extendWithDraw:draws[0] sourceCoord:VT100GridCoordMake(2, 1) destCoord:dest]);
    XCTAssertFalse([run extendWithDraw:draws[0] sourceCoord:VT100GridCoordMake(1, 0) destCoord:dest]);
    XCTAssertFalse([run extendWithDraw:draws[0] sourceCoord:source destCoord:VT100GridCoordMake(6, 5)]);
    XCTAssertFalse([run extendWithDraw:draws[0] sourceCoord:source destCoord:VT100GridCoordMake(5, 6)]);
    XCTAssertTrue([run extendWithDraw:draws[0] sourceCoord:source destCoord:dest]);
    XCTAssertTrue([run extendWithDraw:draws[0] sourceCoord:VT100GridCoordMake(2, 1) destCoord:VT100GridCoordMake(6, 5)]);
}

- (void)testRectangularPlacementDrawsOnceBelowTheCursor {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) {
        XCTSkip(@"No Metal device");
    }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> buffer = [queue commandBuffer];
    iTermKittyImageRenderer *renderer = [[iTermKittyImageRenderer alloc] initWithDevice:device];
    iTermCellRenderConfiguration *config =
        [[iTermCellRenderConfiguration alloc] initWithViewportSize:(vector_uint2){640, 340}
                                              legacyScrollbarWidth:0
                                                             scale:1
                                                hasBackgroundImage:NO
                                                      extraMargins:NSEdgeInsetsZero
                      maximumExtendedDynamicRangeColorComponentValue:1
                                                        colorSpace:[NSColorSpace sRGBColorSpace]
                                                  rightExtraPixels:0
                                            panelReservationPixels:0
                                                          cellSize:kCellSize
                                                         glyphSize:kCellSize
                                            cellSizeWithoutSpacing:kCellSize
                                                          gridSize:VT100GridSizeMake(80, 20)
                                             usingIntermediatePass:NO];
    iTermKittyImageRendererTransientState *state = [renderer createTransientStateForCellConfiguration:config
                                                                                       commandBuffer:buffer];
    NSData *pixels = [NSMutableData dataWithLength:32 * 17 * 3];
    NSString *command = [@"a=T,f=24,s=32,v=17,i=7,U=1,c=80,r=20,z=4;" stringByAppendingString:[pixels base64EncodedStringWithOptions:0]];
    iTermKittyImageDraw *draw = [self drawsForCommands:@[ command ]].firstObject;
    XCTAssertNotNil(draw);
    if (!draw) {
        return;
    }
    [state addDraw:draw];
    for (int y = 0; y < 20; y++) {
        VT100GridCoord start = VT100GridCoordMake(0, y);
        iTermKittyImageRun *run = [[iTermKittyImageRun alloc] initWithDraw:draw sourceCoord:start destCoord:start];
        for (int x = 1; x < 80; x++) {
            VT100GridCoord coord = VT100GridCoordMake(x, y);
            XCTAssertTrue([run extendWithDraw:draw sourceCoord:coord destCoord:coord]);
        }
        [state addRuns:@[ run ]];
    }

    iTermMetalView *view = [[iTermMetalView alloc] initWithFrame:NSMakeRect(0, 0, 640, 340) device:device];
    iTermMetalFrameData *frame = [[iTermMetalFrameData alloc] initWithView:view fullSizeTexturePool:[[iTermTexturePool alloc] init]];
    MTLTextureDescriptor *target = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:config.framebufferPixelFormat
                                                                                      width:640 height:340 mipmapped:NO];
    target.usage = MTLTextureUsageRenderTarget;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = [device newTextureWithDescriptor:target];
    frame.renderEncoder = [buffer renderCommandEncoderWithDescriptor:pass];
    iTermMetalDebugInfo *debug = [[iTermMetalDebugInfo alloc] init];
    state.debugInfo = debug;

    // The image's virtual prototype has z=4. The visible placeholder should still
    // be in the middle pass, not over the cursor or duplicated across passes.
    for (int i = 0; i < 3; i++) {
        renderer.layer = i;
        [renderer drawWithFrameData:frame transientState:state];
        XCTAssertEqual(debug.numberOfRecordedDraws, i == 0 ? 0u : 1u);
    }
    [frame.renderEncoder endEncoding];
    [buffer commit];
    [buffer waitUntilCompleted];
    XCTAssertNil(buffer.error);
}

// The Metal renderer draws each non-virtual placement in exactly one of its three passes, with
// kitty's boundaries: z below -1073741824 under the cells' backgrounds, -1073741824 to -1 under
// the text, and 0 (the default) or more over the text.
- (void)testNonVirtualPlacementsAreDrawnInTheLayerOfTheirZIndex {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) {
        XCTSkip(@"No Metal device");
    }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> buffer = [queue commandBuffer];
    iTermKittyImageRenderer *renderer = [[iTermKittyImageRenderer alloc] initWithDevice:device];
    iTermCellRenderConfiguration *config =
        [[iTermCellRenderConfiguration alloc] initWithViewportSize:(vector_uint2){640, 340}
                                              legacyScrollbarWidth:0
                                                             scale:1
                                                hasBackgroundImage:NO
                                                      extraMargins:NSEdgeInsetsZero
                      maximumExtendedDynamicRangeColorComponentValue:1
                                                        colorSpace:[NSColorSpace sRGBColorSpace]
                                                  rightExtraPixels:0
                                            panelReservationPixels:0
                                                          cellSize:kCellSize
                                                         glyphSize:kCellSize
                                            cellSizeWithoutSpacing:kCellSize
                                                          gridSize:VT100GridSizeMake(80, 20)
                                             usingIntermediatePass:NO];
    iTermKittyImageRendererTransientState *state = [renderer createTransientStateForCellConfiguration:config
                                                                                       commandBuffer:buffer];
    state.visibleRect = NSMakeRect(0, 0, 640, 340);
    NSArray<iTermKittyImageDraw *> *draws =
        [self drawsForCommands:@[ @"a=T,f=24,s=1,v=1,i=1,p=1,c=2,r=1,C=1,q=2,z=-1073741825;/wAA",
                                  @"a=p,i=1,p=2,c=2,r=1,C=1,q=2,z=-1073741824",
                                  @"a=p,i=1,p=3,c=2,r=1,C=1,q=2,z=-1",
                                  @"a=p,i=1,p=4,c=2,r=1,C=1,q=2,z=0" ]];
    XCTAssertEqual(draws.count, 4u);
    for (iTermKittyImageDraw *draw in draws) {
        [state addDraw:draw];
    }

    iTermMetalView *view = [[iTermMetalView alloc] initWithFrame:NSMakeRect(0, 0, 640, 340) device:device];
    iTermMetalFrameData *frame = [[iTermMetalFrameData alloc] initWithView:view fullSizeTexturePool:[[iTermTexturePool alloc] init]];
    MTLTextureDescriptor *target = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:config.framebufferPixelFormat
                                                                                      width:640 height:340 mipmapped:NO];
    target.usage = MTLTextureUsageRenderTarget;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = [device newTextureWithDescriptor:target];
    frame.renderEncoder = [buffer renderCommandEncoderWithDescriptor:pass];
    iTermMetalDebugInfo *debug = [[iTermMetalDebugInfo alloc] init];
    state.debugInfo = debug;

    // The debug info counts every draw recorded so far, so these are running totals: one draw
    // in the first pass, two more in the second and one more in the third.
    const NSUInteger expectedTotals[] = { 1, 3, 4 };
    for (int i = 0; i < 3; i++) {
        renderer.layer = i;
        [renderer drawWithFrameData:frame transientState:state];
        XCTAssertEqual(debug.numberOfRecordedDraws, expectedTotals[i], @"after layer %d", i);
    }
    [frame.renderEncoder endEncoding];
    [buffer commit];
    [buffer waitUntilCompleted];
    XCTAssertNil(buffer.error);
}

@end
