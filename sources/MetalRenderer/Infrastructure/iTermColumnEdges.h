//
//  iTermColumnEdges.h
//  iTerm2
//
//  A row's column geometry as the GPU renderers use it: iTermColumnGeometry's edges, which are in
//  points, and the factor that converts them to pixels. Plain C so Objective-C++ renderers, which
//  can't see Swift classes, can use it.
//

#import <Foundation/Foundation.h>

typedef struct {
    // The x position of each column's left edge, one more than the number of columns, or NULL
    // when every column is one cell wide.
    const float *edges;
    int count;
    // Pixels per unit of `edges`.
    float scale;
} iTermColumnEdges;

NS_INLINE iTermColumnEdges iTermColumnEdgesNone(void) {
    return (iTermColumnEdges){ .edges = NULL, .count = 0, .scale = 0 };
}

// The x position in pixels of a column's left edge. Columns outside the table are one cell wide,
// and the table's last edge is at the grid's right edge, so they stay on the grid.
NS_INLINE float iTermColumnEdgesX(const iTermColumnEdges *columnEdges, int column, float cellWidth) {
    if (!columnEdges->edges || column < 0 || column >= columnEdges->count) {
        return column * cellWidth;
    }
    return columnEdges->edges[column] * columnEdges->scale;
}
