let shaderSource = """
#include <metal_stdlib>
using namespace metal;
struct U {
    float4 sunMoon;   // sun lat, lon, moon lat, lon (radians)
    float4 moonLight; // xyz
    float4 size;      // width, height, points scale, time
    float4 mouse;     // 0..1 position, strength, unused
    float4 fx;        // stars, glow, labels, comets
    float4 fx2;       // aurora, clouds, unused, number of cloud pictures
    float4 station;   // map position, shown
};
struct V { float4 pos [[position]]; float2 uv; };
vertex V vmain(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p };
}
constexpr sampler smp(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
constexpr sampler px(filter::linear, address::clamp_to_edge);
static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float2 toUV(float lat, float lon) { return float2(lon / (2 * M_PI_F) + .5, .5 - lat / M_PI_F); }
// Pixel offset between two map points, going the short way around the globe
static float2 delta(float2 a, float2 b, float2 size) { float2 d = a - b; d.x -= round(d.x); return d * size; }

// The map itself. Redrawn only every few seconds because it changes slowly.
fragment float4 baseMap(V in [[stage_in]], constant U& u [[buffer(0)]],
    texture2d<float> relief [[texture(0)]], texture2d<float> lights [[texture(1)]], texture2d<float> moon [[texture(2)]],
    texture2d<float> land [[texture(3)]], texture2d<float> lines [[texture(4)]], texture2d<float> labels [[texture(5)]]) {
    float2 uv = in.uv, size = u.size.xy; float S = u.size.z;
    float lon = (uv.x - .5) * 2 * M_PI_F, lat = (.5 - uv.y) * M_PI_F;
    // Sun height at this spot on a round Earth
    float h = sin(lat) * sin(u.sunMoon.x) + cos(lat) * cos(u.sunMoon.x) * cos(lon - u.sunMoon.y);
    float alt = asin(clamp(h, -1.0, 1.0)) * 180 / M_PI_F;
    float L = land.sample(px, uv).r, rel = relief.sample(smp, uv).r;

    // Night, three twilight steps, then daylight that strengthens towards the overhead sun
    float e = .5;
    float lit = .09 * smoothstep(-18 - e, -18 + e, alt) + .10 * smoothstep(-12 - e, -12 + e, alt)
              + .12 * smoothstep(-6 - e, -6 + e, alt) + .20 * smoothstep(-4.0, 2.0, alt)
              + .49 * pow(max(h, 0.0), .6);

    float r2 = pow(rel, .65);
    float3 landDay = mix(float3(.24, .36, .62), float3(.84, .92, 1.0), smoothstep(.12, 1.0, r2));
    float3 landNight = mix(float3(.075, .105, .23), float3(.26, .34, .56), smoothstep(.15, .95, r2));
    float3 seaDay = mix(float3(.01, .40, .86), float3(.12, .60, .95), smoothstep(.1, .5, rel));
    float3 seaNight = mix(float3(.014, .040, .130), float3(.03, .085, .23), smoothstep(.1, .5, rel));
    float3 c = mix(mix(seaNight, seaDay, lit), mix(landNight, landDay, lit), L);

    float dark = 1 - smoothstep(-8.0, -.8, alt);
    float city = lights.sample(smp, uv).r;
    float cityGlow = lights.sample(smp, uv, level(3)).r;
    c += dark * (city * float3(1.0, .72, .36) * 1.25 + cityGlow * float3(1.0, .50, .16) * .55);
    c = mix(c, mix(float3(.45, .60, .95), float3(1), lit), lines.sample(px, uv).r * mix(.30, .42, lit));

    // Moon with its real phase
    float R = 21 * S;
    float2 m = delta(uv, toUV(u.sunMoon.z, u.sunMoon.w), size); m.y = -m.y;
    float md = length(m);
    c += float3(.55, .68, 1.0) * .34 * exp(-max(md - R, 0.0) / (13 * S));
    if (md < R + 1) {
        float2 q = m / R; float3 n = float3(q, sqrt(max(0.0, 1 - dot(q, q))));
        float2 muv = float2(atan2(n.x, n.z) / (2 * M_PI_F) + .5, .5 - asin(clamp(n.y, -1.0, 1.0)) / M_PI_F);
        float3 tex = moon.sample(smp, muv, level(0)).rgb;
        float s = smoothstep(-.03, .22, dot(n, u.moonLight.xyz));
        float3 mc = pow(tex, .75) * 1.35 * s + float3(.045, .055, .10) * (1 - s);
        c = mix(c, mc, clamp(R - md + .5, 0.0, 1.0));
    }
    if (u.fx.z > 0) { float4 t = labels.sample(px, uv); c = c * (1 - t.a) + t.rgb; }
    c += (hash(in.pos.xy * .017) - .5) / 255;
    // Alpha remembers where stars may show: dark sea only
    return float4(saturate(c), (1 - L) * saturate(1 - lit * 2.2) * step(R * 1.2, md));
}

static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
}
// Runs every frame: gentle depth, stars, sun glow and pointer light.
fragment float4 frameMain(V in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> base [[texture(0)]],
    texture2d<float> labels [[texture(1)]], texture2d<float> aurora [[texture(2)]], texture2d_array<float> clouds [[texture(3)]], texture2d<float> station [[texture(4)]]) {
    float2 size = u.size.xy; float S = u.size.z, t = u.size.w;
    float2 shift = (u.mouse.xy - .5) * u.mouse.z;
    float2 uv = (in.uv - .5) * .994 + .5 + shift * .005;
    float4 b = base.sample(px, uv); float3 c = b.rgb;
    float LA = (.5 - uv.y) * M_PI_F, LO = (uv.x - .5) * 2 * M_PI_F, deg = abs(LA) * 180 / M_PI_F;
    float H = sin(LA) * sin(u.sunMoon.x) + cos(LA) * cos(u.sunMoon.x) * cos(LO - u.sunMoon.y);
    float clearText = 1;
    if (u.fx2.x + u.fx2.y > 0) clearText = (1 - labels.sample(px, uv).a) * smoothstep(21.0, 22.0, length(delta(uv, toUV(u.sunMoon.z, u.sunMoon.w), size)) / S);   // keeps city names and the moon in front

    // Real clouds: the last day of satellite pictures, gently blended
    if (u.fx2.y > 0 && deg < 72) {
        float n = u.fx2.w, k = fract(t / 120) * n; uint a = min(uint(k), uint(n) - 1), z = (a + 1) % uint(n);   // the newest picture fades back to the oldest
        float v = mix(clouds.sample(smp, uv, a, level(0)).r, clouds.sample(smp, uv, z, level(0)).r, fract(k));
        float around = mix(clouds.sample(smp, uv, a, level(5)).r, clouds.sample(smp, uv, z, level(5)).r, fract(k));
        float cl = smoothstep(.04, .34, v - max(around * .82, mix(.36, .44, smoothstep(30.0, 60.0, deg))) + .02) * (1 - smoothstep(58.0, 72.0, deg));
        float day = smoothstep(-.12, .25, H);
        c = mix(c, mix(float3(.20, .27, .46), float3(.93, .97, 1.0), day), cl * clearText * mix(.38, .62, day));
    }
    // Aurora: position and strength from the live forecast, waving is decorative
    if (u.fx2.x > 0 && deg > 45 && H < .02) {
        float p = aurora.sample(smp, uv).r * 2.55;             // 0..1 chance of aurora
        if (p > .02) {
            float x = uv.x * 2 * M_PI_F;
            float2 ring = float2(cos(x), sin(x));               // no seam at the map edge
            float wave = vnoise(ring * 5 + float2(t * .05, deg * .10)) + .5 * vnoise(ring * 13 - float2(t * .07, deg * .16));
            float ray = vnoise(ring * 46 + float2(wave * 5, t * .16)) * .6 + vnoise(ring * 110 + float2(t * .12, wave * 7)) * .4;
            float band = .5 + .5 * sin(deg * .85 + wave * 7 + t * .10);
            float g = smoothstep(.02, .34, p) * (1 - smoothstep(-.10, .02, H)) * (.30 + .70 * band * band) * (.35 + .95 * ray);
            float3 tint = mix(float3(.10, 1.0, .52), float3(.52, .34, 1.0), smoothstep(.55, 1.0, wave * .75 + (1 - band) * .25));
            c += tint * g * .72 * clearText;
        }
    }

    if (u.fx.x > 0) {
        float2 p = (in.uv + shift * .014) * size / S; float stars = 0;
        for (int k = 0; k < 2; k++) {
            float cell = k == 0 ? 30.0 : 74.0; float2 g = floor(p / cell), f = p - g * cell;
            float a = hash(g + 17.0 * k + 3.1), a2 = hash(g + 51.7 + k), a3 = hash(g + 91.3 - k);
            float r = length(f - cell * (.15 + .7 * float2(a2, a3)));
            float tw = .55 + .45 * sin(t * (.5 + 1.6 * a3) + a2 * 40);
            float w = k == 0 ? .65 : 1.0;
            stars += step(.55, a) * tw * (exp(-r * r / (w * w)) * (.35 + .65 * a2) + (k == 1 ? .16 * exp(-r / 2.2) : 0.0));
        }
        c += 1.35 * stars * b.a * float3(.80, .88, 1.0);
    }

    // Comets: decorative, one now and then, crossing the night side
    if (u.fx.w > 0) {
        float la = (.5 - uv.y) * M_PI_F, lo = (uv.x - .5) * 2 * M_PI_F;
        float h = sin(la) * sin(u.sunMoon.x) + cos(la) * cos(u.sunMoon.x) * cos(lo - u.sunMoon.y);
        float night = 1 - smoothstep(-.24, -.04, h);
        // One slow comet at a time, so it stays smooth at a low frame rate
        for (int k = 0; k < 1 && night > 0; k++) {
            float every = 80.0, lasts = 45.0, tk = t + 77.0;
            float n = floor(tk / every), go = (tk - n * every) / lasts;
            if (go > 1) continue;
            float2 id = float2(n + 3.7, k * 19.3 + 8.1);
            float a1 = hash(id), a2 = hash(id + 41.3), a3 = hash(id + 77.9);
            float2 dir = normalize(float2(a1 < .5 ? -1.0 : 1.0, .12 + .38 * a3));
            float2 mid = float2(u.sunMoon.y / (2 * M_PI_F) + 1 + (a2 - .5) * .16, .22 + .36 * a3);
            float2 q = (delta(uv, mid, size) - dir * (go - .5) * .36 * size.x) / S;
            float back = -dot(q, dir), side = abs(dot(q, float2(-dir.y, dir.x))), r = length(q);
            float wide = 1.1 + max(back, 0.0) * .045;
            float tail = step(0.0, back) * exp(-back / 62) * exp(-side * side / (wide * wide));
            float show = night * sin(M_PI_F * go);
            c += show * (tail * mix(float3(.95, .98, 1.0), float3(.35, .62, 1.0), saturate(back / 90)) * .85
                       + exp(-r * r / 3.2) * float3(1.0, .98, .92) + exp(-r / 6) * float3(.45, .70, 1.0) * .35);
        }
    }

    float2 s = delta(uv, toUV(u.sunMoon.x, u.sunMoon.y), size) / S; float sd = length(s);
    float pulse = u.fx.y > 0 ? sin(t * .8) : 0.0, an = atan2(s.y, s.x);
    float rays = .5 + .5 * sin(an * 12 + (u.fx.y > 0 ? t * .12 : 0.0));
    c += float3(1.0, .80, .38) * (.50 + .08 * pulse) * exp(-sd / (30 + 5 * pulse));
    c += float3(1.0, .90, .55) * .12 * exp(-sd / 130);
    c += float3(1.0, .86, .45) * rays * rays * .55 * exp(-max(sd - 13, 0.0) / (9 + 2 * pulse));
    c = mix(c, mix(float3(1.0, .97, .78), float3(1.0, .80, .22), smoothstep(3.0, 13.0, sd)), 1 - smoothstep(12.0, 13.5, sd));

    if (u.mouse.z > 0) {
        float md = length((in.uv - u.mouse.xy) * size) / S;
        float g = exp(-md * md / (2 * 95 * 95)) * u.mouse.z;
        c += c * g * .38 + float3(.02, .045, .09) * g;
    }
    // Space Station: a small picture at its real position
    if (u.station.z > 0) {
        float2 q = delta(uv, u.station.xy, size) / S;
        if (abs(q.x) < 40 && abs(q.y) < 40) {
            c += float3(.45, .70, 1.0) * .22 * exp(-dot(q, q) / 260);
            float2 suv = (q + float2(21, 12)) / float2(42, 31.5);
            if (all(suv > 0) && all(suv < 1)) { float4 s4 = station.sample(smp, suv); c = c * (1 - s4.a) + s4.rgb; }
        }
    }
    c += (hash(in.pos.xy * .013 + .5) - .5) / 255;
    return float4(saturate(c), 1);
}
"""
