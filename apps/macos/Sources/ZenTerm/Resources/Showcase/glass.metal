// Frosted glass cards, drawn from back to front in one pass. GlassStage.swift compiles this at launch.
#include <metal_stdlib>
using namespace metal;

// Mirrors GlassStage.Sheet.
struct Sheet {
    float2 center;
    float2 turn;
    float2 size;
    float side;
    float distance;
    float glow;
    float halo;
    float opacity;
    float reach;
    uint firstCover;
    uint covers;
};

// Mirrors GlassPalette. Each alpha is the most that part of a card shows.
struct Palette {
    float4 edge;
    float4 streak;
    float4 core;
    float4 unlit;
    float4 lit;
    float4 middle;
    float4 dim;
    float4 pool;
    float4 wash;
    float4 halo;
    float4 shadow;
    float2 cast;
    float glowEdge;
};

// Mirrors GlassStage.Scene.
struct Scene {
    float2 size;
    uint count;
};

struct Corner {
    float4 position [[position]];
    float2 at;
    float2 seen;
    uint self [[flat]];
};

constant float RADIUS = 16;
constant float SLIDE = 0.075;
// Past this distance from its edge a card looks the same frosted or clear.
constant float FROST = 58;

static float2 toStage(constant Sheet &sheet, float2 local) {
    float2 turned = float2(
        local.x * sheet.turn.x - local.y * sheet.turn.y, local.x * sheet.turn.y + local.y * sheet.turn.x);
    return sheet.center + float2(turned.x * sheet.side, turned.y);
}

static float2 fromStage(constant Sheet &sheet, float2 seen) {
    float2 away = seen - sheet.center;
    away.x *= sheet.side;
    return float2(away.x * sheet.turn.x + away.y * sheet.turn.y, away.y * sheet.turn.x - away.x * sheet.turn.y);
}

static float roundedBox(float2 p, float2 extent) {
    float radius = min(RADIUS, min(extent.x, extent.y) * 0.6);
    float2 q = abs(p) - extent + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

static float bell(float x, float width) { return exp(-x * x / (2 * width * width)); }

static float noise(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }

static void lay(thread float3 &sum, thread float &clear, float3 tint, float alpha) {
    sum += clear * tint * alpha;
    clear *= 1 - alpha;
}

vertex Corner glassVertex(
    uint corner [[vertex_id]], uint instance [[instance_id]], constant Sheet *sheets [[buffer(0)]],
    constant Scene &scene [[buffer(1)]]
) {
    Corner out;
    out.self = scene.count - 1 - instance;
    constant Sheet &sheet = sheets[out.self];
    float2 local = (float2(corner & 1, corner >> 1) - 0.5) * (sheet.size + sheet.reach * 2);
    out.at = local + sheet.size * 0.5;
    out.seen = toStage(sheet, local);
    out.position = float4(out.seen.x * 2 / scene.size.x, -out.seen.y * 2 / scene.size.y, 0, 1);
    return out;
}

fragment float4 glassFragment(
    Corner in [[stage_in]], constant Sheet *sheets [[buffer(0)]], constant Palette &palette [[buffer(1)]],
    constant uint *covers [[buffer(2)]]
) {
    constant Sheet &sheet = sheets[in.self];
    float2 q = in.at;
    float2 extent = sheet.size;
    float edge = roundedBox(q - extent * 0.5, extent * 0.5);
    float presence = bell(sheet.distance, 1.581);
    float centre = extent.x + extent.y * 0.5 + sheet.distance * SLIDE * (extent.x + extent.y);
    float3 sum = 0;
    float clear = 1;

    float inside = edge < 0 ? 1 : 0;
    if (abs(edge) < FROST) {
        float cover = 0;
        for (uint index = 0; index < sheet.covers && cover < 3; index++) {
            constant Sheet &front = sheets[covers[sheet.firstCover + index]];
            cover += 1 - smoothstep(-0.5, 0.5, roundedBox(fromStage(front, in.seen), front.size * 0.5));
        }
        float softness = min(cover, 3.0) * 15;
        inside = 1 - smoothstep(-softness - 0.5, softness + 0.5, edge);
        if (cover > 0 || abs(edge) < 2) {
            float side = q.x * smoothstep(0.0, 70.0, abs(q.y - extent.y * 0.5));
            float run = extent.x + q.y + (q.y < extent.y * 0.5 ? -side : side) - centre;
            float streak = bell(run, extent.x * (run < 0 ? 0.24 : 0.09)) * presence;
            float core = bell(run, extent.x * 0.045) * presence;
            float strength =
                palette.edge.a + palette.glowEdge * sheet.glow + streak * palette.streak.a + core * palette.core.a;
            strength *= 1 - 0.6 * smoothstep(0.55, 1.0, q.x / extent.x) * (1 - min(streak, 1.0));
            float3 tint = mix(
                mix(palette.edge.rgb, palette.streak.rgb, saturate(streak * 1.6)), palette.core.rgb,
                min(core, 1.0) * 0.75);
            float width = 0.5 + min(streak, 1.0) * 0.25 + min(core, 1.0) * 0.35;
            float blur = softness * 0.42 + 0.6;
            float sharpLine = 1 - smoothstep(width - 0.5, width + 0.5, abs(edge));
            float softLine = bell(edge, blur) * min(1.0, 5 / (blur + 4));
            lay(sum, clear, tint, min(strength, 0.95) * mix(sharpLine, softLine, saturate(cover)));
        }
    }

    if (inside > 0) {
        float2 light = centre < extent.x ? float2(extent.x - centre, 0)
            : centre < extent.x + extent.y ? float2(0, centre - extent.x)
            : float2(centre - extent.x - extent.y, extent.y);
        lay(sum, clear, palette.pool.rgb, bell(length(q - light), extent.x * 0.26) * presence * palette.pool.a * inside);
        float2 slope = float2(extent.x * 0.6, extent.y);
        float across = saturate(dot(q, slope) / dot(slope, slope));
        float4 top = mix(palette.unlit, palette.lit, sheet.glow);
        float4 middle = float4(palette.middle.rgb, palette.middle.a * (1 + 0.4 * sheet.glow));
        float4 glass = across < 0.5 ? mix(top, middle, across * 2) : mix(middle, palette.dim, across * 2 - 1);
        lay(sum, clear, glass.rgb, glass.a * inside);
        lay(sum, clear, palette.wash.rgb, palette.wash.a * inside);
    }

    if (edge > -1) {
        float outside = (1 - inside) * smoothstep(-1.0, 1.0, edge);
        if (sheet.halo > 0) {
            float faded = 1 - smoothstep(sheet.reach - 60, sheet.reach, edge);
            lay(sum, clear, palette.halo.rgb, palette.halo.a * sheet.halo * exp(-max(edge, 0.0) / 38) * outside * faded);
        }
        float2 fall = float2(sheet.turn.y, sheet.turn.x) * palette.cast.x;
        float fallen = roundedBox(q - fall - extent * 0.5, extent * 0.5);
        lay(sum, clear, palette.shadow.rgb, palette.shadow.a * exp(-max(fallen, 0.0) / palette.cast.y) * outside);
    }

    float grain = (noise(in.position.xy) - 0.5) / 255 * 1.5;
    return float4(max(sum + grain * (1 - clear), 0.0), 1 - clear) * sheet.opacity;
}
