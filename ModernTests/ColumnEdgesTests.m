//
//  ColumnEdgesTests.m
//  ModernTests
//
//  The GPU renderers get a row's column geometry in pixels from its row data, and find each
//  column's x position with iTermColumnEdgesX. The background renderer places and sizes each
//  background run with it.
//
//  Objective-C because iTermColumnEdgesX is an inline C function, which the Swift tests can't see.
//

#import <XCTest/XCTest.h>
#import <Metal/Metal.h>

#import "iTermBackgroundColorRenderer.h"
#import "iTermColumnEdges.h"
#import "iTermMetalRowData.h"
#import "iTermShaderTypes.h"
#import "iTermTextRendererCommon.h"

@interface iTermBackgroundColorRendererTransientState (Testing)
- (void)enumerateSegments:(void (^NS_NOESCAPE)(const iTermBackgroundColorPIU *, size_t))block;
@end

// A Swift class ModernTests cannot see through iTerm2SharedARC-Swift.h; declare just what these
// tests use.
@interface iTermColumnGeometry : NSObject
- (nullable instancetype)initWithEdges:(NSArray<NSNumber *> *)edges cellWidth:(CGFloat)cellWidth;
@end

@interface ColumnEdgesTests : XCTestCase
@end

static const CGFloat kCellWidth = 7.5;

@implementation ColumnEdgesTests

- (void)testRowWithoutGeometryStaysOnTheGrid {
    iTermMetalRowData *rowData = [[iTermMetalRowData alloc] init];
    const float pixelCellWidth = 2 * kCellWidth;
    const iTermColumnEdges edges = [rowData columnEdgesForPixelCellWidth:pixelCellWidth];
    XCTAssertTrue(edges.edges == NULL);
    for (int column = -1; column <= 100; column += 7) {
        XCTAssertEqual(iTermColumnEdgesX(&edges, column, pixelCellWidth), column * pixelCellWidth);
    }
}

// The background renderer's instances for one row of three one-cell runs.
- (NSArray<NSData *> *)backgroundInstancesWithColumnEdges:(iTermColumnEdges)columnEdges {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) {
        return nil;
    }
    iTermCellRenderConfiguration *configuration =
    [[iTermCellRenderConfiguration alloc] initWithViewportSize:(vector_uint2){800, 600}
                                          legacyScrollbarWidth:0
                                                         scale:2.0
                                            hasBackgroundImage:NO
                                                  extraMargins:NSEdgeInsetsZero
                  maximumExtendedDynamicRangeColorComponentValue:1.0
                                                    colorSpace:[NSColorSpace sRGBColorSpace]
                                              rightExtraPixels:0
                                        panelReservationPixels:0
                                                      cellSize:CGSizeMake(2 * kCellWidth, 20)
                                                     glyphSize:CGSizeMake(2 * kCellWidth, 20)
                                        cellSizeWithoutSpacing:CGSizeMake(2 * kCellWidth, 20)
                                                      gridSize:VT100GridSizeMake(80, 24)
                                         usingIntermediatePass:NO];
    iTermBackgroundColorRenderer *renderer = [[iTermBackgroundColorRenderer alloc] initWithDevice:device];
    iTermBackgroundColorRendererTransientState *tState =
    [renderer createTransientStateForCellConfiguration:configuration
                                         commandBuffer:[[device newCommandQueue] commandBuffer]];
    iTermMetalBackgroundColorRLE rles[3];
    for (int i = 0; i < 3; i++) {
        rles[i] = (iTermMetalBackgroundColorRLE){
            .color = simd_make_float4(1, 0, 0, 1),
            .origin = (unsigned short)i,
            .logicalOrigin = (unsigned short)i,
            .count = 1,
            .isDefault = 0
        };
    }
    [tState setColorRLEs:rles count:3 row:0 repeatingRows:1 columnEdges:columnEdges omitClear:NO];
    NSMutableArray<NSData *> *result = [NSMutableArray array];
    [tState enumerateSegments:^(const iTermBackgroundColorPIU *pius, size_t count) {
        for (size_t i = 0; i < count; i++) {
            [result addObject:[NSData dataWithBytes:&pius[i] length:sizeof(pius[i])]];
        }
    }];
    return result;
}

static iTermBackgroundColorPIU PIUFromData(NSData *data) {
    iTermBackgroundColorPIU piu;
    memcpy(&piu, data.bytes, sizeof(piu));
    return piu;
}

// Each background starts where its column is drawn and is exactly as wide, including columns
// narrower than a cell, which must not round down to nothing.
- (void)testBackgroundRunsFollowColumnEdges {
    const CGFloat w = kCellWidth;
    iTermMetalRowData *rowData = [[iTermMetalRowData alloc] init];
    rowData.columnGeometry = [[iTermColumnGeometry alloc] initWithEdges:@[ @0, @(0.93 * w), @(1.60 * w), @(3 * w) ]
                                                              cellWidth:w];
    const float p = 2 * w;
    NSArray<NSData *> *instances = [self backgroundInstancesWithColumnEdges:[rowData columnEdgesForPixelCellWidth:p]];
    if (!instances) {
        XCTSkip(@"No Metal device");
    }
    XCTAssertEqual(instances.count, 3);
    const float expectedLeft[] = { 0, 0.93 * p, 1.60 * p };
    const float expectedLength[] = { 0.93, 0.67, 1.40 };
    for (int i = 0; i < 3; i++) {
        const iTermBackgroundColorPIU piu = PIUFromData(instances[i]);
        XCTAssertEqualWithAccuracy(piu.offset.x, expectedLeft[i], 0.001, @"run %d", i);
        XCTAssertEqualWithAccuracy(piu.runLength, expectedLength[i], 0.001, @"run %d", i);
    }
}

- (void)testBackgroundRunsWithoutGeometryAreWholeCells {
    NSArray<NSData *> *instances = [self backgroundInstancesWithColumnEdges:iTermColumnEdgesNone()];
    if (!instances) {
        XCTSkip(@"No Metal device");
    }
    XCTAssertEqual(instances.count, 3);
    for (int i = 0; i < 3; i++) {
        const iTermBackgroundColorPIU piu = PIUFromData(instances[i]);
        XCTAssertEqual(piu.offset.x, i * 2 * kCellWidth);
        XCTAssertEqual(piu.runLength, 1);
    }
}

// Edges in points are scaled to the renderer's pixels, and columns outside the table are one cell
// wide.
- (void)testEdgesAreScaledToPixels {
    const CGFloat w = kCellWidth;
    iTermMetalRowData *rowData = [[iTermMetalRowData alloc] init];
    rowData.columnGeometry = [[iTermColumnGeometry alloc] initWithEdges:@[ @0, @(0.93 * w), @(1.60 * w), @(3 * w) ]
                                                              cellWidth:w];
    XCTAssertNotNil(rowData.columnGeometry);
    const float p = 2 * w;
    const iTermColumnEdges edges = [rowData columnEdgesForPixelCellWidth:p];
    XCTAssertEqual(edges.count, 4);
    XCTAssertEqual(iTermColumnEdgesX(&edges, 0, p), 0);
    XCTAssertEqualWithAccuracy(iTermColumnEdgesX(&edges, 1, p), 0.93 * p, 0.001);
    XCTAssertEqualWithAccuracy(iTermColumnEdgesX(&edges, 2, p), 1.60 * p, 0.001);
    XCTAssertEqualWithAccuracy(iTermColumnEdgesX(&edges, 3, p), 3 * p, 0.001);
    XCTAssertEqualWithAccuracy(iTermColumnEdgesX(&edges, 5, p), 5 * p, 0.001, @"past the table");
    XCTAssertEqual(iTermColumnEdgesX(&edges, -1, p), -p, @"before the table");
}

@end
