// SPDX-License-Identifier: MPL-2.0

/// The preview's Metal shaders, compiled at run time so the package needs no build step
/// for them (the system caches the compiled library).
///
/// Beads: one instance per move, expanded in the vertex shader from the move's two points
/// (`Toolpath.points`) and its width and height into a 10-vertex prism with pointed ends:
/// a diamond cross-section whose normals point away from the axis, so it shades round.
/// Moves that shouldn't show (travel, hidden line types) collapse to a degenerate triangle.
/// Scrubbing changes only `firstMove` and the instance count.
let previewShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Segment { float width; float height; float speed; uint info; };

struct Uniforms {
    float4x4 viewProjection;
    float4 eye;
    float4 light;
    float4 travelColor;
    float4 markerColor;
    float4 markerPosition;   // xyz; w: size in mm
    float4 gridColor;
    uint firstMove;
    uint coloring;
    uint toolCount;
    uint pad;
    float rangeMin;
    float rangeMax;
    float pad1;
    float pad2;
};

constant uint kindTravel = 0;
constant uint kindExtrusion = 1;

struct ShadedOut {
    float4 position [[position]];
    float3 normal;
    float3 world;
    float3 color;
};

struct LineOut {
    float4 position [[position]];
    float4 color;
};

static float3 gradientColor(constant float4 *gradient, float t) {
    float x = clamp(t, 0.0, 1.0) * 4.0;
    uint i = min(uint(x), 3u);
    return mix(gradient[i].rgb, gradient[i + 1].rgb, x - float(i));
}

static float3 segmentColor(Segment s, constant Uniforms &u, constant float4 *features,
                           constant float4 *gradient, constant float4 *tools) {
    uint feature = (s.info >> 8) & 0xff;
    uint tool = (s.info >> 16) & 0xff;
    float value;
    switch (u.coloring) {
        case 0: return features[feature].rgb;
        case 1: value = s.speed; break;
        case 2: value = float(s.info >> 24) / 255.0; break;
        case 3: value = s.height; break;
        case 4: value = s.width; break;
        case 5: value = max(0.0, (s.width - s.height) * s.height + 0.785398 * s.height * s.height) * s.speed; break;
        default: return tools[min(tool, u.toolCount - 1)].rgb;
    }
    float span = u.rangeMax - u.rangeMin;
    return gradientColor(gradient, span > 1e-6 ? (value - u.rangeMin) / span : 0.5);
}

vertex ShadedOut beadVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                            const device packed_float3 *points [[buffer(0)]],
                            const device Segment *segments [[buffer(1)]],
                            constant Uniforms &u [[buffer(2)]],
                            constant float4 *features [[buffer(3)]],
                            constant uchar *visible [[buffer(4)]],
                            constant float4 *gradient [[buffer(5)]],
                            constant float4 *tools [[buffer(6)]]) {
    ShadedOut out;
    uint m = u.firstMove + iid;
    Segment s = segments[m];
    uint kind = s.info & 0xff;
    uint feature = (s.info >> 8) & 0xff;
    float3 p0 = float3(points[m]);
    float3 p1 = float3(points[m + 1]);
    float3 d = p1 - p0;
    float len = length(d);
    if (kind != kindExtrusion || visible[feature] == 0 || len < 1e-5) {
        out.position = float4(0.0, 0.0, 2.0, 1.0);
        out.normal = float3(0.0);
        out.world = float3(0.0);
        out.color = float3(0.0);
        return out;
    }
    float3 dir = d / len;
    float3 side = cross(dir, float3(0.0, 0.0, 1.0));
    float sideLength = length(side);
    side = sideLength > 1e-4 ? side / sideLength : float3(1.0, 0.0, 0.0);
    float3 up = cross(side, dir);
    float hw = max(s.width, 0.05) * 0.5;
    float hh = max(s.height, 0.05) * 0.5;
    float3 position;
    float3 normal;
    if (vid >= 8) {
        bool atEnd = vid == 9;
        normal = atEnd ? dir : -dir;
        position = (atEnd ? p1 : p0) - float3(0.0, 0.0, hh) + normal * hw;
    } else {
        bool atEnd = vid >= 4;
        uint corner = vid & 3;
        float3 center = (atEnd ? p1 : p0) - float3(0.0, 0.0, hh);
        normal = corner == 0 ? up : corner == 1 ? side : corner == 2 ? -up : -side;
        position = center + normal * (corner % 2 == 0 ? hh : hw);
    }
    out.position = u.viewProjection * float4(position, 1.0);
    out.normal = normal;
    out.world = position;
    out.color = segmentColor(s, u, features, gradient, tools);
    return out;
}

vertex ShadedOut markerVertex(uint vid [[vertex_id]],
                              const device packed_float3 *mesh [[buffer(0)]],
                              constant Uniforms &u [[buffer(2)]]) {
    ShadedOut out;
    float3 local = float3(mesh[vid * 2]);
    float3 normal = float3(mesh[vid * 2 + 1]);
    float3 position = u.markerPosition.xyz + local * u.markerPosition.w;
    out.position = u.viewProjection * float4(position, 1.0);
    out.normal = normal;
    out.world = position;
    out.color = u.markerColor.rgb;
    return out;
}

fragment float4 shadedFragment(ShadedOut in [[stage_in]], constant Uniforms &u [[buffer(2)]]) {
    float3 n = normalize(in.normal);
    float3 v = normalize(u.eye.xyz - in.world);
    if (dot(n, v) < 0.0) { n = -n; }
    float3 l = normalize(u.light.xyz);
    float key = max(dot(n, l), 0.0);
    float head = max(dot(n, v), 0.0);
    float3 h = normalize(l + v);
    float specular = pow(max(dot(n, h), 0.0), 32.0) * 0.12;
    return float4(in.color * (0.28 + 0.42 * key + 0.34 * head) + specular, 1.0);
}

vertex LineOut travelVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                            const device packed_float3 *points [[buffer(0)]],
                            const device Segment *segments [[buffer(1)]],
                            constant Uniforms &u [[buffer(2)]]) {
    LineOut out;
    uint m = u.firstMove + iid;
    if ((segments[m].info & 0xff) != kindTravel) {
        out.position = float4(0.0, 0.0, 2.0, 1.0);
        out.color = float4(0.0);
        return out;
    }
    out.position = u.viewProjection * float4(float3(points[m + vid]), 1.0);
    out.color = u.travelColor;
    return out;
}

vertex LineOut gridVertex(uint vid [[vertex_id]],
                          const device packed_float3 *vertices [[buffer(0)]],
                          constant Uniforms &u [[buffer(2)]]) {
    LineOut out;
    out.position = u.viewProjection * float4(float3(vertices[vid]), 1.0);
    out.color = u.gridColor;
    return out;
}

fragment float4 lineFragment(LineOut in [[stage_in]]) {
    return in.color;
}
"""
