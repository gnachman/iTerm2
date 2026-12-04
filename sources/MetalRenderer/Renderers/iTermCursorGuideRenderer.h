#import <Foundation/Foundation.h>

#import "iTermMetalCellRenderer.h"

NS_ASSUME_NONNULL_BEGIN

// The most scissor rectangles the guide can be drawn in at once.
enum {
    iTermCursorGuideMaximumScissorRects = 4
};

@interface iTermCursorGuideRendererTransientState : iTermMetalCellRendererTransientState
// set to -1 if cursor's row is not currently visible.
- (void)setRow:(int)row;

// Makes the next draw cover only the given scissor rectangles, whose origin is the viewport's
// top left, instead of the whole guide. At most iTermCursorGuideMaximumScissorRects are kept; a
// count of 0 goes back to drawing the whole guide. The guide's buffers and texture are set up
// once and each rectangle adds only a draw call, and the scissor rectangle is set back to the
// whole viewport afterward.
- (void)setScissorRects:(const MTLScissorRect * _Nullable)rects count:(int)count;
@end

@interface iTermCursorGuideRenderer : NSObject<iTermMetalCellRenderer>

@property (nonatomic) BOOL enabled;

- (nullable instancetype)initWithDevice:(id<MTLDevice>)device NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)setColor:(nullable NSColor *)color;

@end

NS_ASSUME_NONNULL_END
