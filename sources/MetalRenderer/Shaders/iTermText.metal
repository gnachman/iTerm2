#import "iTermTextShaderCommon.h"
#import <metal_math>

static float4 iTermAlphaVectorForTextColor(float4 textColor) {
    constexpr float4 blackVector = float4(0, 0, 1, 0);
    constexpr float4 redVector = float4(0, 1, 0, 0);
    constexpr float4 greenVector = float4(1, 0, 0, 0);
    constexpr float4 yellowVector = float4(0, 0, 0, 1);

    // Low thresholds bias toward heavier text for mid-tones.
    constexpr float threshold = 0.6;

    // https://gitlab.com/gnachman/iterm2/wikis/macOS-Mojave-Regression-Challenge
    if (textColor.x + textColor.y > threshold * 2) {
        return yellowVector;
    } else if (textColor.y > threshold) {
        return greenVector;
    } else if (textColor.x > threshold) {
        return redVector;
    } else {
        return blackVector;
    }
}

#pragma mark - HDR text

// sRGB transfer function (encoded -> linear light), valid for the extended range
// too. Both branches are evaluated; select() keeps the one that applies, so the
// pow of a near-zero base in the unused branch is harmless.
static float3 iTermSRGBToLinear(float3 encoded) {
    const float3 c = max(encoded, float3(0));
    const float3 low = c / 12.92;
    const float3 high = powr((c + 0.055) / 1.055, float3(2.4));
    return select(high, low, c <= 0.04045);
}

// Inverse of iTermSRGBToLinear. Values above 1 encode to above 1, which the fp16
// extended-range framebuffer shows brighter than reference white.
static float3 iTermLinearToSRGB(float3 linear) {
    const float3 l = max(linear, float3(0));
    const float3 low = l * 12.92;
    const float3 high = 1.055 * powr(l, float3(1.0 / 2.4)) - 0.055;
    return select(high, low, l <= 0.0031308);
}

// Brightens a text color for HDR text. The gain is applied in linear light so
// "3x" means three times the light, like the HDR cursor's brightness. If the
// brightest channel would pass the display's headroom, the whole color is scaled
// down together instead of letting that channel clip, so the hue stays the same.
// A gain of 1 or less leaves the color unchanged.
static float3 iTermHDRBoostTextColorByGain(float3 encoded, float gain, float headroom) {
    if (gain <= 1.0) {
        return encoded;
    }
    const float3 linear = iTermSRGBToLinear(encoded);
    const float peak = max(linear.x, max(linear.y, linear.z));
    float effectiveGain = gain;
    if (peak > 0.0) {
        effectiveGain = min(gain, max(1.0, headroom / peak));
    }
    return iTermLinearToSRGB(linear * effectiveGain);
}

// Brightens a text color outside a filled box cursor by the pane's HDR text gain.
// `eligible` is the glyph's iTermTextPIU.hdrEligible; 0 (a light cell background)
// leaves the color unchanged.
static float3 iTermHDRBoostTextColor(float3 encoded, float eligible, constant iTermTextHDRInfo *hdrInfo) {
    if (eligible == 0.0) {
        return encoded;
    }
    return iTermHDRBoostTextColorByGain(encoded, hdrInfo->gain, hdrInfo->headroom);
}

// Brightens a text color inside a filled box cursor by iTermTextCursorInfo.hdrGain. The
// driver sets that gain to 1 when text over the cursor cell's own background would not be
// HDR text, so this needs no per-glyph eligibility test.
static float3 iTermHDRBoostCursorTextColor(float3 encoded,
                                           constant iTermTextCursorInfo *cursorInfo,
                                           constant iTermTextHDRInfo *hdrInfo) {
    return iTermHDRBoostTextColorByGain(encoded, cursorInfo->hdrGain, hdrInfo->headroom);
}

// Is a fragment at `gridPosition` inside the cell under a filled box cursor?
static bool iTermTextIsUnderCursor(float2 gridPosition,
                                   constant iTermTextCursorInfo *cursorInfo) {
    return (cursorInfo->enabled != 0 &&
            gridPosition.x >= cursorInfo->rect.x &&
            gridPosition.x < cursorInfo->rect.z &&
            gridPosition.y >= cursorInfo->rect.y &&
            gridPosition.y < cursorInfo->rect.w);
}

// Slow path: taken for all underlined code paths and all solid background code paths (because they aren't used
// and I don't want to spend time testing dead code right now).
vertex iTermTextVertexFunctionOutput
iTermTextVertexShader(uint vertexID [[ vertex_id ]],
                      constant float2 *offset [[ buffer(iTermVertexInputIndexOffset) ]],
                      constant iTermVertex *vertexArray [[ buffer(iTermVertexInputIndexVertices) ]],
                      constant vector_uint2 *viewportSizePointer  [[ buffer(iTermVertexInputIndexViewportSize) ]],
                      constant iTermVertexTextInfoStruct *textInfo  [[ buffer(iTermVertexTextInfo) ]],
                      constant iTermTextPIU *perInstanceUniforms [[ buffer(iTermVertexInputIndexPerInstanceUniforms) ]],
                      unsigned int iid [[instance_id]]) {
    iTermTextVertexFunctionOutput out;

    // pixelSpacePosition is in pixels
    float2 pixelSpacePosition = vertexArray[vertexID].position.xy + perInstanceUniforms[iid].offset.xy + offset[0];
    float2 viewportSize = float2(*viewportSizePointer);

    out.clipSpacePosition.xy = pixelSpacePosition / viewportSize;
    out.clipSpacePosition.z = 0.0;
    out.clipSpacePosition.w = 1;
    out.verticalOffset = textInfo->verticalOffset;
    out.backgroundTextureCoordinate = pixelSpacePosition / viewportSize;
    out.backgroundTextureCoordinate.y = 1 - out.backgroundTextureCoordinate.y;
    out.textureOffset = perInstanceUniforms[iid].textureOffset;
    out.textureCoordinate = vertexArray[vertexID].textureCoordinate + perInstanceUniforms[iid].textureOffset;
    out.textColor = perInstanceUniforms[iid].textColor;
    out.viewportSize = viewportSize;

    out.cellOffset = perInstanceUniforms[iid].offset.xy + offset[0];
    out.gridPosition = vertexArray[vertexID].position.xy + perInstanceUniforms[iid].offset.xy;
    out.underlineStyle = perInstanceUniforms[iid].underlineStyle;
    out.underlineColor = perInstanceUniforms[iid].underlineColor;
    out.alphaVector = iTermAlphaVectorForTextColor(out.textColor);
    out.hdrEligible = perInstanceUniforms[iid].hdrEligible;
    out.flags = textInfo->flags;
    out.predecessorWasUnderlined = (iid > 0 &&
                                    perInstanceUniforms[iid - 1].offset.y == perInstanceUniforms[iid].offset.y &&
                                    perInstanceUniforms[iid - 1].offset.x >= perInstanceUniforms[iid].offset.x - textInfo->cellWidth &&
                                    perInstanceUniforms[iid - 1].offset.x <= perInstanceUniforms[iid].offset.x &&
                                    (perInstanceUniforms[iid - 1].underlineStyle == perInstanceUniforms[iid].underlineStyle));
    out.successorWillBeUnderlined = (iid + 1 < textInfo->numInstances &&
                                     perInstanceUniforms[iid].offset.y == perInstanceUniforms[iid + 1].offset.y &&
                                     perInstanceUniforms[iid].offset.x >= perInstanceUniforms[iid + 1].offset.x - textInfo->cellWidth &&
                                     perInstanceUniforms[iid].offset.x <= perInstanceUniforms[iid + 1].offset.x &&
                                     (perInstanceUniforms[iid].underlineStyle == perInstanceUniforms[iid + 1].underlineStyle));
    return out;
}

vertex iTermTextVertexFunctionOutputEmoji
iTermTextVertexShaderEmoji(uint vertexID [[ vertex_id ]],
                           constant float2 *offset [[ buffer(iTermVertexInputIndexOffset) ]],
                           constant iTermVertex *vertexArray [[ buffer(iTermVertexInputIndexVertices) ]],
                           constant vector_uint2 *viewportSizePointer  [[ buffer(iTermVertexInputIndexViewportSize) ]],
                           constant iTermVertexTextInfoStruct *textInfo  [[ buffer(iTermVertexTextInfo) ]],
                           constant iTermTextPIU *perInstanceUniforms [[ buffer(iTermVertexInputIndexPerInstanceUniforms) ]],
                           unsigned int iid [[instance_id]]) {
    iTermTextVertexFunctionOutputEmoji out;

    // pixelSpacePosition is in pixels
    float2 pixelSpacePosition = vertexArray[vertexID].position.xy + perInstanceUniforms[iid].offset.xy + offset[0];
    float2 viewportSize = float2(*viewportSizePointer);

    out.clipSpacePosition.xy = pixelSpacePosition / viewportSize;
    out.clipSpacePosition.z = 0.0;
    out.clipSpacePosition.w = 1;

    out.textureCoordinate = vertexArray[vertexID].textureCoordinate + perInstanceUniforms[iid].textureOffset;

    return out;
}

// Not emoji, not underlined, not using the solid background color optimization, not macOS 10.14
vertex iTermTextVertexFunctionOutputBlending
iTermTextVertexShaderBlending(uint vertexID [[ vertex_id ]],
                              constant float2 *offset [[ buffer(iTermVertexInputIndexOffset) ]],
                              constant iTermVertex *vertexArray [[ buffer(iTermVertexInputIndexVertices) ]],
                              constant vector_uint2 *viewportSizePointer  [[ buffer(iTermVertexInputIndexViewportSize) ]],
                              constant iTermVertexTextInfoStruct *textInfo  [[ buffer(iTermVertexTextInfo) ]],
                              constant iTermTextPIU *perInstanceUniforms [[ buffer(iTermVertexInputIndexPerInstanceUniforms) ]],
                              unsigned int iid [[instance_id]]) {
    iTermTextVertexFunctionOutputBlending out;

    // pixelSpacePosition is in pixels
    float2 pixelSpacePosition = vertexArray[vertexID].position.xy + perInstanceUniforms[iid].offset.xy + offset[0];
    float2 viewportSize = float2(*viewportSizePointer);

    out.clipSpacePosition.xy = pixelSpacePosition / viewportSize;
    out.clipSpacePosition.z = 0.0;
    out.clipSpacePosition.w = 1;

    out.textureCoordinate = vertexArray[vertexID].textureCoordinate + perInstanceUniforms[iid].textureOffset;
    out.backgroundTextureCoordinate = pixelSpacePosition / viewportSize;
    out.backgroundTextureCoordinate.y = 1 - out.backgroundTextureCoordinate.y;
    out.textColor = perInstanceUniforms[iid].textColor;

    return out;
}


// Not emoji, not underlined, macOS 10.14 (no subpixel AA support)
vertex iTermTextVertexFunctionOutputMonochrome
iTermTextVertexShaderMonochrome(uint vertexID [[ vertex_id ]],
                                constant float2 *offset [[ buffer(iTermVertexInputIndexOffset) ]],
                                constant iTermVertex *vertexArray [[ buffer(iTermVertexInputIndexVertices) ]],
                                constant vector_uint2 *viewportSizePointer  [[ buffer(iTermVertexInputIndexViewportSize) ]],
                                constant iTermVertexTextInfoStruct *textInfo [[ buffer(iTermVertexTextInfo) ]],
                                constant iTermTextPIU *perInstanceUniforms [[ buffer(iTermVertexInputIndexPerInstanceUniforms) ]],
                                unsigned int iid [[instance_id]]) {
    iTermTextVertexFunctionOutputMonochrome out;

    // pixelSpacePosition is in pixels
    float2 pixelSpacePosition = vertexArray[vertexID].position.xy + perInstanceUniforms[iid].offset.xy + offset[0];
    float2 viewportSize = float2(*viewportSizePointer);

    out.clipSpacePosition.xy = pixelSpacePosition / viewportSize;
    out.clipSpacePosition.z = 0.0;
    out.clipSpacePosition.w = 1;

    out.textureCoordinate = vertexArray[vertexID].textureCoordinate + perInstanceUniforms[iid].textureOffset;
    out.textColor = perInstanceUniforms[iid].textColor;
    out.alphaVector = iTermAlphaVectorForTextColor(out.textColor);
    out.gridPosition = vertexArray[vertexID].position.xy + perInstanceUniforms[iid].offset.xy;
    out.hdrEligible = perInstanceUniforms[iid].hdrEligible;

    return out;
}

// The underlining fragment shaders are separate from the non-underlining ones
// because of an apparent compiler bug. See issue 6779.

#pragma mark - Fragment Shaders

// "Blending" is slower but can deal with any combination of foreground/background
// color components. It's used when there's a background image, a badge,
// broadcast image stripes, or anything else nontrivial behind the text.

// This function is shared by blending and monochrome because Emoji without underline doesn't take the background color into account.
fragment float4
iTermTextFragmentShaderWithBlendingEmoji(iTermTextVertexFunctionOutputEmoji in [[stage_in]],
                                         texture2d<float> texture [[ texture(iTermTextureIndexPrimary) ]],
                                         texture2d<float> drawable [[ texture(iTermTextureIndexBackground) ]],
                                         texture2d<float> colorModels [[ texture(iTermTextureIndexSubpixelModels) ]],
                                         constant iTermTextureDimensions *dimensions  [[ buffer(iTermFragmentInputIndexTextureDimensions) ]]) {
    constexpr sampler textureSampler(mag_filter::linear,
                                     min_filter::linear);

    return texture.sample(textureSampler, in.textureCoordinate);
}

fragment float4
iTermTextFragmentShaderWithBlending(iTermTextVertexFunctionOutputBlending in [[stage_in]],
                                    texture2d<float> texture [[ texture(iTermTextureIndexPrimary) ]],
                                    texture2d<float> drawable [[ texture(iTermTextureIndexBackground) ]],
                                    texture2d<float> colorModels [[ texture(iTermTextureIndexSubpixelModels) ]],
                                    constant iTermTextureDimensions *dimensions  [[ buffer(iTermFragmentInputIndexTextureDimensions) ]]) {
    constexpr sampler textureSampler(mag_filter::linear,
                                     min_filter::linear);

    float4 bwColor = texture.sample(textureSampler, in.textureCoordinate);
    const float4 backgroundColor = drawable.sample(textureSampler, in.backgroundTextureCoordinate);

    // Not emoji, not underlined.
    if (bwColor.x == 1 && bwColor.y == 1 && bwColor.z == 1) {
        discard_fragment();
    }

    return RemapColor(in.textColor * 17.0, backgroundColor, bwColor, colorModels);
}

fragment float4
iTermTextFragmentShaderWithBlendingUnderlinedEmoji(iTermTextVertexFunctionOutput in [[stage_in]],
                                                   texture2d<float> texture [[ texture(iTermTextureIndexPrimary) ]],
                                                   texture2d<float> drawable [[ texture(iTermTextureIndexBackground) ]],
                                                   texture2d<float> colorModels [[ texture(iTermTextureIndexSubpixelModels) ]],
                                                   constant iTermTextureDimensions *dimensions  [[ buffer(iTermFragmentInputIndexTextureDimensions) ]]) {
    constexpr sampler textureSampler(mag_filter::linear,
                                     min_filter::linear);

    float4 bwColor = texture.sample(textureSampler, in.textureCoordinate);

    float strikethroughWeight = 0;
    float2 clipSpacePosition = in.clipSpacePosition.xy;
    clipSpacePosition.y += in.verticalOffset;
    if (in.underlineStyle & iTermMetalGlyphAttributesUnderlineStrikethroughFlag) {
        strikethroughWeight = ComputeWeightOfUnderlineRegular(iTermMetalGlyphAttributesUnderlineStrikethrough,
                                                              clipSpacePosition,
                                                              in.viewportSize,
                                                              in.cellOffset,
                                                              dimensions->strikethroughOffset,
                                                              dimensions->strikethroughThickness,
                                                              dimensions->textureSize,
                                                              in.textureOffset,
                                                              in.textureCoordinate,
                                                              dimensions->glyphSize,
                                                              dimensions->cellSize,
                                                              texture,
                                                              textureSampler,
                                                              dimensions->scale,
                                                              (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                              in.predecessorWasUnderlined,
                                                              in.successorWillBeUnderlined);
    }

    // Underlined emoji code path
    const float underlineWeight = ComputeWeightOfUnderlineRegular((in.underlineStyle & iTermMetalGlyphAttributesUnderlineBitmask),
                                                                  clipSpacePosition,
                                                                  in.viewportSize,
                                                                  in.cellOffset,
                                                                  dimensions->underlineOffset,
                                                                  dimensions->underlineThickness,
                                                                  dimensions->textureSize,
                                                                  in.textureOffset,
                                                                  in.textureCoordinate,
                                                                  dimensions->glyphSize,
                                                                  dimensions->cellSize,
                                                                  texture,
                                                                  textureSampler,
                                                                  dimensions->scale,
                                                                  (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                                  in.predecessorWasUnderlined,
                                                                  in.successorWillBeUnderlined);
    return mix(bwColor,
               in.underlineColor,
               max(strikethroughWeight, underlineWeight));
}

fragment float4
iTermTextFragmentShaderWithBlendingUnderlined(iTermTextVertexFunctionOutput in [[stage_in]],
                                              texture2d<float> texture [[ texture(iTermTextureIndexPrimary) ]],
                                              texture2d<float> drawable [[ texture(iTermTextureIndexBackground) ]],
                                              texture2d<float> colorModels [[ texture(iTermTextureIndexSubpixelModels) ]],
                                              constant iTermTextureDimensions *dimensions  [[ buffer(iTermFragmentInputIndexTextureDimensions) ]]) {
    constexpr sampler textureSampler(mag_filter::linear,
                                     min_filter::linear);

    float4 bwColor = texture.sample(textureSampler, in.textureCoordinate);
    const float4 backgroundColor = drawable.sample(textureSampler, in.backgroundTextureCoordinate);

    // Underlined not emoji.
    float strikethroughWeight = 0;
    float2 clipSpacePosition = in.clipSpacePosition.xy;
    clipSpacePosition.y += in.verticalOffset;
    if (in.underlineStyle & iTermMetalGlyphAttributesUnderlineStrikethroughFlag) {
        strikethroughWeight = ComputeWeightOfUnderlineInverted(iTermMetalGlyphAttributesUnderlineStrikethrough,
                                                               clipSpacePosition,
                                                               in.viewportSize,
                                                               in.cellOffset,
                                                               dimensions->strikethroughOffset,
                                                               dimensions->strikethroughThickness,
                                                               dimensions->textureSize,
                                                               in.textureOffset,
                                                               in.textureCoordinate,
                                                               dimensions->glyphSize,
                                                               dimensions->cellSize,
                                                               texture,
                                                               textureSampler,
                                                               dimensions->scale,
                                                               (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                               in.predecessorWasUnderlined,
                                                               in.successorWillBeUnderlined);
    }
    const float underlineWeight = ComputeWeightOfUnderlineInverted(in.underlineStyle & iTermMetalGlyphAttributesUnderlineBitmask,
                                                                   clipSpacePosition,
                                                                   in.viewportSize,
                                                                   in.cellOffset,
                                                                   dimensions->underlineOffset,
                                                                   dimensions->underlineThickness,
                                                                   dimensions->textureSize,
                                                                   in.textureOffset,
                                                                   in.textureCoordinate,
                                                                   dimensions->glyphSize,
                                                                   dimensions->cellSize,
                                                                   texture,
                                                                   textureSampler,
                                                                   dimensions->scale,
                                                                   (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                                   in.predecessorWasUnderlined,
                                                                   in.successorWillBeUnderlined);
    const float combinedWidth = max(strikethroughWeight, underlineWeight);
    if (combinedWidth == 0 && bwColor.x == 1 && bwColor.y == 1 && bwColor.z == 1) {
        discard_fragment();
    }

    float4 textColor = RemapColor(in.textColor * 17.0, backgroundColor, bwColor, colorModels);
    return mix(textColor, in.underlineColor, combinedWidth);
}

#pragma mark - Monochrome
// macOS 10.14+ code path (no subpixel AA support)

// Color and return sample from texture
fragment float4
iTermTextFragmentShaderMonochrome(iTermTextVertexFunctionOutputMonochrome in [[stage_in]],
                                  texture2d<float> texture [[ texture(iTermTextureIndexPrimary) ]],
                                  texture2d<float> drawable [[ texture(iTermTextureIndexBackground) ]],
                                  constant iTermTextureDimensions *dimensions  [[ buffer(iTermFragmentInputIndexTextureDimensions) ]],
                                  constant iTermTextCursorInfo *cursorInfo [[ buffer(iTermFragmentInputIndexTextCursor) ]],
                                  constant iTermTextHDRInfo *hdrInfo [[ buffer(iTermFragmentInputIndexTextHDR) ]]) {
    constexpr sampler textureSampler(mag_filter::linear,
                                     min_filter::linear);

    float4 textureColor = texture.sample(textureSampler, in.textureCoordinate);
    float4 result = in.textColor;
    // Glyph weight comes from the original color (via the vertex shader), so HDR
    // text keeps the same stroke weight as normal text.
    float4 alphaVector = in.alphaVector;
    if (iTermTextIsUnderCursor(in.gridPosition, cursorInfo)) {
        result = cursorInfo->color;
        alphaVector = iTermAlphaVectorForTextColor(result);
        result.xyz = iTermHDRBoostCursorTextColor(result.xyz, cursorInfo, hdrInfo);
    } else {
        result.xyz = iTermHDRBoostTextColor(result.xyz, in.hdrEligible, hdrInfo);
    }
    result.w = dot(textureColor, alphaVector);
    result.xyz *= result.w;
    return result;
}

// Return sample from texture plus underline
fragment float4
iTermTextFragmentShaderMonochromeUnderlinedEmoji(iTermTextVertexFunctionOutput in [[stage_in]],
                                                 texture2d<float> texture [[ texture(iTermTextureIndexPrimary) ]],
                                                 texture2d<float> drawable [[ texture(iTermTextureIndexBackground) ]],
                                                 constant iTermTextureDimensions *dimensions  [[ buffer(iTermFragmentInputIndexTextureDimensions) ]],
                                                 constant iTermTextCursorInfo *cursorInfo [[ buffer(iTermFragmentInputIndexTextCursor) ]],
                                                 constant iTermTextHDRInfo *hdrInfo [[ buffer(iTermFragmentInputIndexTextHDR) ]]) {
    constexpr sampler textureSampler(mag_filter::linear,
                                     min_filter::linear);

    float4 textureColor = texture.sample(textureSampler, in.textureCoordinate);

    float strikethroughWeight = 0;
    float2 clipSpacePosition = in.clipSpacePosition.xy;
    clipSpacePosition.y += in.verticalOffset;
    if (in.underlineStyle & iTermMetalGlyphAttributesUnderlineStrikethroughFlag) {
        strikethroughWeight = ComputeWeightOfUnderlineRegular(iTermMetalGlyphAttributesUnderlineStrikethrough,
                                                              clipSpacePosition,
                                                              in.viewportSize,
                                                              in.cellOffset,
                                                              dimensions->strikethroughOffset,
                                                              dimensions->strikethroughThickness,
                                                              dimensions->textureSize,
                                                              in.textureOffset,
                                                              in.textureCoordinate,
                                                              dimensions->glyphSize,
                                                              dimensions->cellSize,
                                                              texture,
                                                              textureSampler,
                                                              dimensions->scale,
                                                              (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                              in.predecessorWasUnderlined,
                                                              in.successorWillBeUnderlined);
    }

    // Underlined emoji code path
    const float underlineWeight = ComputeWeightOfUnderlineRegular((in.underlineStyle & iTermMetalGlyphAttributesUnderlineBitmask),
                                                                 clipSpacePosition,
                                                                 in.viewportSize,
                                                                 in.cellOffset,
                                                                 dimensions->underlineOffset,
                                                                 dimensions->underlineThickness,
                                                                 dimensions->textureSize,
                                                                 in.textureOffset,
                                                                 in.textureCoordinate,
                                                                 dimensions->glyphSize,
                                                                 dimensions->cellSize,
                                                                 texture,
                                                                 textureSampler,
                                                                 dimensions->scale,
                                                                  (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                                  in.predecessorWasUnderlined,
                                                                  in.successorWillBeUnderlined);
    // The emoji keeps its own colors, but its underline is text-colored and
    // gets the HDR boost, as in MonochromeUnderlined.
    float4 underlineColor = in.underlineColor;
    if (iTermTextIsUnderCursor(in.gridPosition, cursorInfo)) {
        underlineColor.xyz = iTermHDRBoostCursorTextColor(underlineColor.xyz, cursorInfo, hdrInfo);
    } else {
        underlineColor.xyz = iTermHDRBoostTextColor(underlineColor.xyz, in.hdrEligible, hdrInfo);
    }
    float4 result = mix(textureColor,
                       underlineColor,
                       max(strikethroughWeight, underlineWeight));
    result.xyz *= result.w;
    return result;
}

// Return colored sample from texture plus underline
fragment float4
iTermTextFragmentShaderMonochromeUnderlined(iTermTextVertexFunctionOutput in [[stage_in]],
                                            texture2d<float> texture [[ texture(iTermTextureIndexPrimary) ]],
                                            texture2d<float> drawable [[ texture(iTermTextureIndexBackground) ]],
                                            constant iTermTextureDimensions *dimensions  [[ buffer(iTermFragmentInputIndexTextureDimensions) ]],
                                            constant iTermTextCursorInfo *cursorInfo [[ buffer(iTermFragmentInputIndexTextCursor) ]],
                                            constant iTermTextHDRInfo *hdrInfo [[ buffer(iTermFragmentInputIndexTextHDR) ]]) {
    constexpr sampler textureSampler(mag_filter::linear,
                                     min_filter::linear);

    float4 textureColor = texture.sample(textureSampler, in.textureCoordinate);

    float strikethroughWeight = 0;
    float2 clipSpacePosition = in.clipSpacePosition.xy;
    clipSpacePosition.y += in.verticalOffset;
    if (in.underlineStyle & iTermMetalGlyphAttributesUnderlineStrikethroughFlag) {
        strikethroughWeight = ComputeWeightOfUnderlineRegular(iTermMetalGlyphAttributesUnderlineStrikethrough,
                                                              clipSpacePosition,
                                                              in.viewportSize,
                                                              in.cellOffset,
                                                              dimensions->strikethroughOffset,
                                                              dimensions->strikethroughThickness,
                                                              dimensions->textureSize,
                                                              in.textureOffset,
                                                              in.textureCoordinate,
                                                              dimensions->glyphSize,
                                                              dimensions->cellSize,
                                                              texture,
                                                              textureSampler,
                                                              dimensions->scale,
                                                              (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                              in.predecessorWasUnderlined,
                                                              in.successorWillBeUnderlined);
    }
    // Underlined not emoji.
    const float underlineWeight = ComputeWeightOfUnderlineRegular((in.underlineStyle & iTermMetalGlyphAttributesUnderlineBitmask),
                                                                  clipSpacePosition,
                                                                  in.viewportSize,
                                                                  in.cellOffset,
                                                                  dimensions->underlineOffset,
                                                                  dimensions->underlineThickness,
                                                                  dimensions->textureSize,
                                                                  in.textureOffset,
                                                                  in.textureCoordinate,
                                                                  dimensions->glyphSize,
                                                                  dimensions->cellSize,
                                                                  texture,
                                                                  textureSampler,
                                                                  dimensions->scale,
                                                                  (in.flags & iTermTextVertexInfoFlagsSolidUnderlines) != 0,
                                                                  in.predecessorWasUnderlined,
                                                                  in.successorWillBeUnderlined);

    float4 recoloredTextColor = in.textColor;
    float4 underlineColor = in.underlineColor;
    float4 alphaVector = in.alphaVector;
    if (iTermTextIsUnderCursor(in.gridPosition, cursorInfo)) {
        recoloredTextColor = cursorInfo->color;
        alphaVector = iTermAlphaVectorForTextColor(recoloredTextColor);
        recoloredTextColor.xyz = iTermHDRBoostCursorTextColor(recoloredTextColor.xyz, cursorInfo, hdrInfo);
        underlineColor.xyz = iTermHDRBoostCursorTextColor(underlineColor.xyz, cursorInfo, hdrInfo);
    } else {
        recoloredTextColor.xyz = iTermHDRBoostTextColor(recoloredTextColor.xyz, in.hdrEligible, hdrInfo);
        underlineColor.xyz = iTermHDRBoostTextColor(underlineColor.xyz, in.hdrEligible, hdrInfo);
    }
    recoloredTextColor.w = dot(textureColor, alphaVector);

    float4 result = mix(recoloredTextColor,
                       underlineColor,
                       max(strikethroughWeight, underlineWeight));
    result.xyz *= result.w;
    return result;
}
