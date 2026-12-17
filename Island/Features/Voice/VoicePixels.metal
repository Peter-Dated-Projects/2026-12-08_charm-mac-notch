#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Breaks a soft glow into square cells with a gap a quarter of a cell wide (one pixel on a Retina screen at 2 pt). Each cell takes the glow's colour at its
// centre, and is lit or dark by comparing the glow's strength with a 4×4 Bayer threshold, so a fading glow thins
// out into scattered cells instead of turning translucent.
[[ stitchable ]] half4 voicePixels(float2 position, SwiftUI::Layer layer, float cell) {
    float2 index = floor(position / cell);
    float2 inCell = position - index * cell;
    if (inCell.x >= cell * 0.75 || inCell.y >= cell * 0.75) return half4(0.0);

    half4 colour = layer.sample((index + 0.5) * cell);
    const float bayer[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    int2 b = int2(index) & 3;
    float threshold = (bayer[b.y * 4 + b.x] + 0.5) / 16.0;
    if (float(colour.a) < threshold) return half4(0.0);
    // The layer is premultiplied; a lit cell shows the glow's full colour.
    return half4(colour.rgb / max(colour.a, half(0.001)), 1.0);
}

