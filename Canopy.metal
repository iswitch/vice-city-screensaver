#include <metal_stdlib>
using namespace metal;

struct Scene {
    float4 camera;
    float4 angles;
    float4 sky;
    float2 pixelSize;
    uint2 skyPlates;
};

struct Tree {
    float4 location;
    float4 motion;
    float4 silhouette;
};

struct SkyVarying {
    float4 position [[position]];
};

struct PalmVarying {
    float4 position [[position]];
    half4 silhouette [[flat]];
};

vertex SkyVarying skyVertex(uint id [[vertex_id]]) {
    float2 points[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 p = points[id];
    return { float4(p, 0.99999, 1) };
}

// Stops from zenith to horizon for dawn, day, golden hour, sunset, blue hour and night.
constant float3 palette[6][5] = {
    { float3(0.35, 0.46, 0.90), float3(0.56, 0.56, 0.96), float3(0.80, 0.61, 0.92), float3(0.98, 0.60, 0.77), float3(1.0, 0.68, 0.55) },
    { float3(0.01, 0.58, 0.92), float3(0.02, 0.71, 0.93), float3(0.16, 0.80, 0.89), float3(0.53, 0.88, 0.87), float3(0.81, 0.96, 0.82) },
    { float3(0.01, 0.62, 0.74), float3(0.13, 0.66, 0.78), float3(0.70, 0.59, 0.89), float3(0.97, 0.64, 0.75), float3(1.0, 0.72, 0.46) },
    { float3(0.41, 0.38, 0.68), float3(0.55, 0.43, 0.69), float3(0.80, 0.45, 0.67), float3(0.97, 0.54, 0.54), float3(1.0, 0.66, 0.35) },
    { float3(0.06, 0.08, 0.53), float3(0.12, 0.05, 0.72), float3(0.35, 0.08, 0.88), float3(0.65, 0.16, 0.85), float3(0.87, 0.20, 0.58) },
    { float3(0.047, 0.061, 0.18), float3(0.075, 0.080, 0.26), float3(0.145, 0.105, 0.34), float3(0.235, 0.130, 0.38), float3(0.43, 0.18, 0.43) }
};

float3 skyGradient(uint index, float altitude) {
    float point = clamp(altitude, 0.0, 1.0) * 4.0;
    uint band = min(uint(point), 3u);
    return mix(palette[index][band], palette[index][band + 1], point - float(band));
}

half3 skyColor(float2 pixel, constant Scene& scene) {
    float phase = scene.angles.w;
    float2 uv = pixel * scene.pixelSize;
    float altitude = uv.y + 0.055 * sin(uv.x * 2.7) - 0.021 * cos(phase + uv.x * 3.8);
    float3 color = skyGradient(scene.skyPlates.x, altitude);
    if (scene.sky.x > 0) color = mix(color, skyGradient(scene.skyPlates.y, altitude), scene.sky.x);

    // Low, stretched cloud bands drift with the same seamless period as the camera.
    float fold = sin(uv.x * 8.0 + phase) * 0.55 + cos(uv.x * 16.0 - phase) * 0.15;
    float clouds = sin(uv.y * 59.0 + fold + sin(uv.x * 3.9 - phase)) * 0.62;
    clouds += sin(uv.y * 133.0 + uv.x * 5.0 + fold * 2.0) * 0.26;
    float horizon = smoothstep(0.48, 0.83, uv.y) * (1.0 - 0.38 * uv.y);
    color += float3(0.075, 0.041, 0.047) * (clouds - 0.15) * horizon * (1.0 - scene.sky.z * 0.64);
    float2 ray = (uv - float2(0.75 + 0.07 * sin(phase), 0.69 + 0.13 * cos(phase))) * float2(1.7, 3.1);
    float scatter = 1.0 - smoothstep(0.0, 1.8, dot(ray, ray));
    color += float3(1.0, 0.65, 0.46) * scene.sky.y * scatter;
    color = mix(color, color * float3(0.90, 0.92, 0.99), scene.sky.z * 0.30);

    // Keep dark fronds readable against the upper night sky while preserving the horizon.
    float nightLift = (1.0 - smoothstep(0.10, 0.66, uv.y)) * (scene.sky.z / 0.86);
    color += float3(0.024, 0.045, 0.080) * nightLift;

    if (scene.sky.z > 0.0 && uv.y < 0.64) {
        float2 starUV = (uv + float2(0.003 * sin(phase), 0.003 * cos(phase))) * float2(112, 63);
        uint2 cell = uint2(max(floor(starUV), 0.0));
        uint h = cell.x * 197113u ^ cell.y * 376393u;
        h = (h ^ (h >> 15)) * 0x85ebca6bu;
        h ^= (h >> 13);
        if ((h & 255u) < 3u) {
            float2 offset = float2((h >> 8) & 31u, (h >> 16) & 31u) / 83.0 + 0.30;
            float2 d = fract(starUV) - offset;
            float point = 1.0 - smoothstep(0.00006, 0.0026, dot(d, d));
            color += float3(0.78, 0.86, 1.0) * point * scene.sky.z *
                (0.10 + 0.024 * sin(phase * 2.0 + float(h & 63u))) * (1.0 - smoothstep(0.43, 0.63, uv.y));
        }
    }
    // A sub-channel, stable dither avoids visible bands on the large soft gradient.
    float dither = fract(52.9829189 * fract(dot(floor(pixel), float2(0.06711056, 0.00583715)))) - 0.5;
    color += dither / 255.0;
    return half3(clamp(color, 0.0, 1.0));
}

fragment half4 skyFragment(SkyVarying in [[stage_in]], constant Scene& scene [[buffer(0)]]) {
    return half4(skyColor(in.position.xy, scene), 1.0h);
}

vertex PalmVarying palmVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                              const device float4* mesh [[buffer(0)]], constant Tree* trees [[buffer(1)]],
                              constant Scene& scene [[buffer(2)]]) {
    float4 v = mesh[id];
    Tree tree = trees[instance];
    float3 local = v.xyz;
    float3 p = local * tree.location.w;
    float c = tree.motion.x, s = tree.motion.y;
    p.xz = float2(c * p.x + s * p.z, -s * p.x + c * p.z);
    float wind = smoothstep(0.0, 17.0, local.y);
    // The base of each petiole shares the trunk's wind displacement.
    float localBend = mix(0.025, length(local.xz) * 0.072, v.w);
    p.x += wind * localBend * sin(scene.angles.w * 11.0 + tree.motion.z + local.z * 0.23);
    p.z += wind * localBend * 0.45 * cos(scene.angles.w * 7.0 + tree.motion.z + local.x * 0.34);
    p += tree.location.xyz - scene.camera.xyz;

    float yawC = cos(scene.angles.x), yawS = sin(scene.angles.x);
    p.xz = float2(yawC * p.x - yawS * p.z, yawS * p.x + yawC * p.z);
    float pitchC = cos(scene.angles.y), pitchS = sin(scene.angles.y);
    float y = pitchC * p.y - pitchS * p.z;
    float z = pitchS * p.y + pitchC * p.z;
    float rollC = cos(scene.angles.z), rollS = sin(scene.angles.z);
    float2 p2 = float2(rollC * p.x - rollS * y, rollS * p.x + rollC * y);
    const float near = 0.14, far = 156.0;
    float4 position = float4(p2.x * scene.camera.w * scene.sky.w, p2.y * scene.camera.w,
                             z * far / (far - near) - far * near / (far - near), z);
    return { position, half4(tree.silhouette) };
}

fragment half4 palmFragment(PalmVarying in [[stage_in]], constant Scene& scene [[buffer(0)]]) {
    half3 color = in.silhouette.rgb;
    // Fade once against the sky. Overlapping leaflets must never accumulate opacity.
    if (in.silhouette.a < 1.0h) {
        color = mix(skyColor(in.position.xy, scene), color, in.silhouette.a);
    }
    return half4(color, 1.0h);
}
