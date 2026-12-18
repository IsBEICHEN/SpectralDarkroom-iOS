#include <metal_stdlib>
using namespace metal;

// Interpolate the two neighboring control colors on a circular hue scale.
// Achromatic values stay neutral, including black-and-white film output.
static float3 mixBands(float3 rgb, constant float4 *bands) {
    float hi = max(rgb.r, max(rgb.g, rgb.b));
    float lo = min(rgb.r, min(rgb.g, rgb.b));
    float chroma = hi - lo;
    if (chroma < 1e-5f) return rgb;
    float l = (hi + lo) * 0.5f;
    float s = chroma / max(1e-5f, 1.0f - abs(2.0f * l - 1.0f));
    float h = hi == rgb.r ? (rgb.g - rgb.b) / chroma :
              hi == rgb.g ? (rgb.b - rgb.r) / chroma + 2.0f :
                            (rgb.r - rgb.g) / chroma + 4.0f;
    h = (h < 0.0f ? h + 6.0f : h) * 60.0f;
    int b = 0;
    for (int i = 1; i < 8; ++i) if (h >= bands[i].x) b = i;
    float4 left = bands[b], right = bands[(b + 1) % 8];
    float weight = smoothstep(left.x, b == 7 ? 360.0f : right.x, h);
    float3 delta = mix(left.yzw, right.yzw, weight);
    if (all(delta == 0.0f)) return rgb;
    float mask = smoothstep(0.0f, 0.12f, chroma);
    h = (h + delta.x) / 360.0f;
    s = saturate(s * (1.0f + delta.y));
    l = delta.z > 0.0f ? mix(l, 1.0f, 0.65f * delta.z) : l * (1.0f + 0.65f * delta.z);
    float3 wave = saturate(abs(fract(h + float3(0.0f, 2.0f/3.0f, 1.0f/3.0f)) * 6.0f - 3.0f) - 1.0f);
    float3 adjusted = l + (wave - 0.5f) * ((1.0f - abs(2.0f * l - 1.0f)) * s);
    return mix(rgb, adjusted, mask);
}

// .cube entries use R-fastest ordering. Interpolate in encoded Display P3
// after the tone curve and before quantization for all output paths.
static float3 applyCube(float3 rgb, device const float4 *table, uint n) {
    float3 pos = saturate((rgb - table[0].xyz) / (table[1].xyz - table[0].xyz)) * float(n - 1);
    uint3 lo = min(uint3(pos), uint3(n - 2));
    float3 t = pos - float3(lo);
    uint z = n * n;
    device const float4 *p = table + 2 + lo.x + n * lo.y + z * lo.z;
    float3 a = mix(mix(p[0].rgb, p[1].rgb, t.x), mix(p[n].rgb, p[n+1].rgb, t.x), t.y);
    float3 b = mix(mix(p[z].rgb, p[z+1].rgb, t.x), mix(p[z+n].rgb, p[z+n+1].rgb, t.x), t.y);
    return mix(a, b, t.z);
}

// Each local layer uses three float4s: handles in source pixels, the three
// corrections plus an enable flag, and feather/inversion. Mix in linear P3.
static float selectionWeight(float2 xy, constant float4 *layer, uint kind, float paint) {
    float feather = max(0.00001f, layer[2].x);
    float2 delta = layer[0].zw - layer[0].xy;
    float2 p = xy - layer[0].xy;
    float weight = paint;
    if (kind == 0) {
        float t = dot(p, delta) / max(0.00001f, dot(delta, delta));
        weight = 1.0f - smoothstep(0.5f - 0.5f * feather, 0.5f + 0.5f * feather, t);
    } else if (kind == 1) {
        float r = length(p) / max(0.00001f, length(delta));
        weight = 1.0f - smoothstep(1.0f - feather, 1.0f, r);
    }
    return layer[2].y > 0 ? 1.0f - weight : weight;
}

static float3 localPrint(float3 rgb, float2 xy, constant float4 *layers, float paint) {
    float3 values = float3(0);
    for (uint kind = 0; kind < 3; ++kind) {
        constant float4 *layer = layers + kind * 3;
        if (layer[1].w > 0) {
            values += layer[1].xyz * selectionWeight(xy, layer, kind, paint);
        }
    }
    if (all(values == 0.0f)) return rgb;
    float3 linear = select(pow((rgb + 0.055f) / 1.055f, float3(2.4f)),
                           rgb / 12.92f, rgb <= 0.04045f);
    linear *= exp2(values.x + float3(0.54f, 0.0f, -0.69f) * values.y);
    float luma = dot(linear, float3(0.22897f, 0.69174f, 0.07929f));
    linear = saturate(luma + (linear - luma) * max(0.0f, 1.0f + values.z));
    return select(1.055f * pow(linear, float3(1.0f / 2.4f)) - 0.055f,
                  linear * 12.92f, linear <= 0.0031308f);
}

kernel void finishPrint(texture2d<float, access::sample> input [[texture(0)]],
                        device uchar *output [[buffer(0)]],
                        device const ushort *curve [[buffer(1)]],
                        constant float4 *params [[buffer(2)]],
                        device const float4 *cube [[buffer(3)]],
                        device const uchar *brush [[buffer(4)]],
                        uint2 p [[thread_position_in_grid]]) {
    uint width = input.get_width();
    if (p.x >= width || p.y >= input.get_height()) return;
    constexpr sampler taps(coord::pixel, address::clamp_to_edge, filter::linear);
    float2 xy = float2(p) + 0.5f;
    float4 options = params[0], bounds = params[1], flags = params[2];
    float3 rgb = input.read(p).rgb;
    if (options.z > 0.0f) {
        // Luma-only unsharp mask with a soft threshold to avoid boosting flat noise.
        float radius = max(0.5f, options.w);
        float2 dx = float2(radius, 0), dy = float2(0, radius);
        float3 neighbors = input.sample(taps, xy - dx).rgb + input.sample(taps, xy + dx).rgb
                         + input.sample(taps, xy - dy).rgb + input.sample(taps, xy + dy).rgb;
        float detail = dot(rgb - neighbors * 0.25f, float3(0.22897f, 0.69174f, 0.07929f));
        rgb = saturate(rgb + options.z * clamp(detail, -0.12f, 0.12f) * smoothstep(0.001f, 0.012f, abs(detail)));
    }
    if (flags.x > 0) rgb = mixBands(rgb, params + 3);
    if (options.x != 0.0f) {
        float r = length((xy - bounds.xy) / bounds.zw) * 0.70710678f;
        float weight = smoothstep(0.02f + 0.6f * options.y, 0.75f + 0.35f * options.y, r);
        rgb *= exp2(options.x * weight);
    }
    ushort3 result = ushort3(saturate(rgb) * 65535.0f + 0.5f);
    if (flags.z > 0) result = ushort3(curve[result.r], curve[result.g], curve[result.b]);
    if (flags.w > 0.0f) {
        float3 before = float3(result) / 65535.0f;
        float3 after = applyCube(before, cube, uint(params[11].x));
        result = ushort3(saturate(mix(before, after, flags.w)) * 65535.0f + 0.5f);
    }
    uint index = p.y * width + p.x;
    if (params[11].y > 0.0f) {
        float paint = params[11].z > 0 ? float(brush[index]) / 255.0f : 0.0f;
        float3 adjusted = localPrint(float3(result) / 65535.0f, xy, params + 12, paint);
        result = ushort3(saturate(adjusted) * 65535.0f + 0.5f);
    }
    if (flags.y > 0) {
        ((device ushort4 *)output)[index] = ushort4(result, 65535);
    } else {
        ((device uchar4 *)output)[index] = uchar4(uchar3(result >> 8), 255);
    }
}
