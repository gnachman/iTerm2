#ifndef ITERM_
#define ShaderTypes_h

#include <simd/simd.h>

typedef enum iTermVertexInputIndex {
    iTermVertexInputIndexVertices,
    iTermVertexInputIndexViewportSize,
    iTermVertexInputIndexPerInstanceUniforms,
    iTermVertexInputIndexOffset,
    iTermVertexInputIndexCursorDescription,
    iTermVertexInputIndexDefaultBackgroundColorInfo,  // Points at iTermMetalBackgroundColorInfo
    iTermVertexTextInfo,
    iTermVertexColorArray,  // Points at per-quad vector_float4 color
} iTermVertexInputIndex;

typedef enum iTermTextureIndex {
    iTermTextureIndexPrimary = 0,

    // A texture containing the background we're drawing over.
    iTermTextureIndexBackground = 1,

    // Texture with subpixel model data for blending.
    iTermTextureIndexSubpixelModels = 2,
} iTermTextureIndex;

typedef enum {
    iTermFragmentBufferIndexMarginColor = 0,  // Points at a single float4
    iTermFragmentInputIndexTextureDimensions = 2,  // Points at iTermTextureDimensions
    iTermFragmentBufferIndexIndicatorAlpha = 3, // Points at a single float giving alpha value
    iTermFragmentBufferIndexFullScreenFlashColor = 4, // Points at a float4
    iTermFragmentInputIndexAlpha = 5,  // float4 pointer. Used by transparent windows on 10.14
    iTermFragmentInputIndexColor = 6,  // float4. Gives color for letterboxes/pillarboxes
    iTermFragmentBufferIndexScale = 7,  // backing scale factor float
    iTermFragmentInputIndexTextCursor = 8,  // Points at iTermTextCursorInfo
    iTermFragmentInputIndexTextHDR = 9  // Points at iTermTextHDRInfo
} iTermFragmentBufferIndex;

// AND with mask to remove strikethrough bit
#define iTermMetalGlyphAttributesUnderlineBitmask 7
// OR this to set the strikethrough bit
#define iTermMetalGlyphAttributesUnderlineStrikethroughFlag 8
// If this grows update the size of the bit field in iTermMetalGlyphAttributes.
typedef enum {
    iTermMetalGlyphAttributesUnderlineNone = 0,
    iTermMetalGlyphAttributesUnderlineSingle = 1,
    iTermMetalGlyphAttributesUnderlineDouble = 2,
    iTermMetalGlyphAttributesUnderlineDashedSingle = 3,
    iTermMetalGlyphAttributesUnderlineCurly = 4,
    iTermMetalGlyphAttributesUnderlineHyperlink = 5,  // Rendered as a single with a dashed under it. Used for underlined text with hyperlink.
    iTermMetalGlyphAttributesUnderlineDotted = 6,
    iTermMetalGlyphAttributesUnderlineDashed = 7,

    iTermMetalGlyphAttributesUnderlineStrikethrough = iTermMetalGlyphAttributesUnderlineStrikethroughFlag,
    iTermMetalGlyphAttributesUnderlineStrikethroughAndSingle = iTermMetalGlyphAttributesUnderlineStrikethroughFlag + 1,
    iTermMetalGlyphAttributesUnderlineStrikethroughAndDouble = iTermMetalGlyphAttributesUnderlineStrikethroughFlag + 2,
    iTermMetalGlyphAttributesUnderlineStrikethroughAndDashedSingle = iTermMetalGlyphAttributesUnderlineStrikethroughFlag + 3,
    iTermMetalGlyphAttributesUnderlineStrikethroughAndCurly = iTermMetalGlyphAttributesUnderlineStrikethroughFlag + 4,
    iTermMetalGlyphAttributesUnderlineStrikethroughAndDotted = iTermMetalGlyphAttributesUnderlineStrikethroughFlag + 6,
    iTermMetalGlyphAttributesUnderlineStrikethroughAndDashed = iTermMetalGlyphAttributesUnderlineStrikethroughFlag + 7,
} iTermMetalGlyphAttributesUnderline;

typedef enum {
    iTermBackgroundColorRendererModeAll = 0,
    iTermBackgroundColorRendererModeDefaultOnly = 1,
    iTermBackgroundColorRendererModeNondefaultOnly = 2
} iTermBackgroundColorRendererMode;

typedef struct {
    vector_float4 defaultBackgroundColor;  // Emulates the iTermBackgroundColorView.
    iTermBackgroundColorRendererMode mode;
} iTermMetalBackgroundColorInfo;

typedef struct {
    // Distance in pixel space from origin
    vector_float2 position;

    // Distance in texture space from origin
    vector_float2 textureCoordinate;
} iTermVertex;

typedef struct iTermTextPIU {
#ifdef __cplusplus
    iTermTextPIU() {}
#endif
    // Offset from vertex in pixels.
    vector_float2 offset;

    // Offset of source texture
    vector_float2 textureOffset;

    // Values in 0-1. This will be composited over what's already rendered.
    vector_float4 textColor;

    // What kind of underline to draw. The offset is provided in iTermTextureDimensions.
    iTermMetalGlyphAttributesUnderline underlineStyle;

    // 1 if the cell's background is dark enough for HDR text to brighten this
    // glyph, else 0. See iTermTextHDRInfo. (It fits in padding before
    // underlineColor, so it doesn't make the struct bigger.)
    float hdrEligible;

    // Color for underline, if one is to be drawn
    vector_float4 underlineColor;
} iTermTextPIU;

typedef struct {
    // Offset from vertex in pixels.
    vector_float2 offset;

    // Offset of source texture in pixels.
    vector_float2 textureOffset;
} iTermMarkPIU;

typedef struct {
    float y;
    vector_float4 color;
    float rightInset;
} iTermLineStyleMarkPIU;

typedef struct {
    // Offset from vertex
    vector_float2 offset;

    // Number of cells occupied (stretches to the right). Fractional when a natural-width row's
    // columns aren't one cell wide.
    float runLength;

    // Number of rows occupied (stretches down)
    unsigned short numRows;

    // Background color
    vector_float4 color;

    // Is default background color?
    unsigned char isDefault;
} iTermBackgroundColorPIU;

typedef struct {
    vector_float4 color;
    vector_float4 defaultBackgroundColor;
    float yOffset;
} iTermMarginExtensionPIU;

typedef struct {
    vector_float4 color;
    vector_float2 origin;
} iTermCursorDescription;

typedef struct {
    vector_float2 textureSize;  // Size of texture atlas in pixels
    vector_float2 glyphSize;  // Size of a glyph within the atlas in pixels
    vector_float2 cellSize;  // Size of a cell
    vector_float2 underlineOffset;  // Distance from bottom left of cell to underline in pixels
    float underlineThickness;  // Thickness of underline in pixels
    vector_float2 strikethroughOffset;
    float strikethroughThickness;
    float scale;  // 2 for retina, 1 for non retina
} iTermTextureDimensions;

// Describes a filled box cursor so the text fragment shader can draw the
// pixels inside it in the cursor text color. Coloring by pixel rather
// than by glyph matters for a glyph that spans cells, such as a ligature: only
// the part inside the cursor takes the cursor color. Issue 13203.
typedef struct {
    // The cursor box (see iTermBlockCursorFrame) as minX, minY, maxX, maxY in
    // grid pixel coordinates: the space of a glyph quad's vertex position plus
    // its PIU offset, before the viewport offset.
    vector_float4 rect;
    // Text color inside `rect`, already crossfaded for smooth blink.
    vector_float4 color;
    // Nonzero when `rect` and `color` are valid.
    int enabled;
    // The HDR text gain for the pixels inside `rect` (see iTermTextHDRInfo), in place of the
    // gain text gets elsewhere. 1 or less means no boost, as on a cursor that does not fade.
    // While a cursor fades with Smooth Blink it grows toward the text's gain, so the character
    // does not brighten in one step when the cursor stops being drawn (see
    // iTermHDRTextUnderFadingCursor). The display's headroom still limits it.
    float hdrGain;
} iTermTextCursorInfo;

// HDR text. The text fragment shaders multiply a glyph's color, in linear light,
// by `gain` so it can render brighter than reference white. 1 means no boost.
// Glyphs whose PIU has hdrEligible == 0 (a light cell background) are not
// boosted.
// The framebuffer is fp16 in an extended sRGB-curve color space whenever gain can
// exceed 1, so the result is re-encoded with the sRGB transfer function.
typedef struct {
    float gain;
    // The display's potential EDR headroom. A boosted color is scaled down as a
    // whole so its largest channel stays at or below this, keeping its hue.
    float headroom;
} iTermTextHDRInfo;

// A box cursor is at most two cells wide, so while sliding it overlaps at most
// three columns.
#define iTermBoxCursorMaxColumns 3

#define iTermTextVertexInfoFlagsSolidUnderlines 1
typedef struct {
    int flags;  // See iTermTextVertexInfoFlags defines
    float glyphWidth;
    float cellWidth;
    unsigned int numInstances;
    float verticalOffset;  // For non-grid-aligned text, such as offscreen command line.
} iTermVertexTextInfoStruct;

typedef struct {
    vector_float4 color;
    float lineOffset;     // distance from cell bottom in pixels
    float lineThickness;  // in pixels
    int style;            // iTermMetalGlyphAttributesUnderline base style or strikethrough
    float scale;
} iTermUnderlineSpanInfo;

#endif
