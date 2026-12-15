import Foundation

/// Shader source for the stage. Scenes are compiled when the app starts, so a scene is just
/// text: the same text can come from a file in the user's Scenes folder.
enum Shaders {
    /// Prepended to every scene. A scene only has to define `float4 scene(SCENE_ARGS)`.
    static let header = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 rt;        // width, height, time, frame time
        float4 audio;     // bass, mid, high, level            (0..1)
        float4 beat;      // beat phase, bar phase, bpm, kick  (kick decays from 1)
        float4 chan;      // level of deck A, deck B, synth, input
        float4 misc;      // crossfader, beat count, frame number, reduced motion
        float4 m0;        // macros: HUE, WARP, ZOOM, DENSITY
        float4 m1;        // macros: GLOW, SPEED, TRAILS, STROBE
        float4 spots[12]; // controls being moved: x, y, heat, hue
        float4 ripA[16];  // control events: x, y, age in seconds (-1 = none), hue
        float4 ripB[16];  // strength, kind (0 knob, 1 button), -, -
        float4 notes[16]; // notes: x, velocity, age (-1 = none), seconds since release (-1 = held)
    };

    struct VOut { float4 pos [[position]]; float2 uv; };

    vertex VOut vmain(uint vid [[vertex_id]]) {
        VOut o;
        float2 p = float2((vid << 1) & 2, vid & 2);
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv = float2(p.x, 1.0 - p.y);
        return o;
    }

    static float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }
    static float vnoise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float a = hash21(i), b = hash21(i + float2(1, 0)), c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }
    static float fbm(float2 p) {
        float v = 0.0, a = 0.5;
        for (int i = 0; i < 5; i++) { v += a * vnoise(p); p = p * 2.03 + 11.7; a *= 0.5; }
        return v;
    }
    static float3 hsv(float h, float s, float v) {
        float3 k = float3(1.0, 2.0 / 3.0, 1.0 / 3.0);
        float3 q = abs(fract(float3(h) + k) * 6.0 - 3.0);
        return v * mix(float3(1.0), clamp(q - 1.0, 0.0, 1.0), s);
    }
    static float2x2 rot(float a) { float c = cos(a), s = sin(a); return float2x2(c, -s, s, c); }
    /// Screen position (0..1, origin top-left) to centred coordinates with square pixels: y in -1..1.
    static float2 centred(float2 uv, float aspect) { return (uv - 0.5) * float2(aspect, 1.0) * 2.0; }

    #define SCENE_ARGS float2 uv, float2 p, constant Uniforms& u, texture2d<float> prev, texture2d<float> spec, texture2d<float> wave, sampler smp
    #define SPECTRUM(x) spec.sample(smp, float2(x, 0.5)).r
    #define WAVE(x) wave.sample(smp, float2(x, 0.5)).r
    """#

    /// Appended to every scene.
    static let footer = #"""

    fragment float4 fmain(VOut in [[stage_in]], constant Uniforms& u [[buffer(0)]],
                          texture2d<float> prev [[texture(0)]], texture2d<float> spec [[texture(1)]],
                          texture2d<float> wave [[texture(2)]]) {
        constexpr sampler smp(filter::linear, address::clamp_to_edge);
        float2 p = centred(in.uv, u.rt.x / u.rt.y);
        float4 c = scene(in.uv, p, u, prev, spec, wave, smp);
        return float4(clamp(c.rgb, 0.0, 16.0), 1.0);
    }
    """#

    static let neon = #"""
    // NEON: lasers over a grid floor. Controls throw light where they sit on screen.
    float4 scene(SCENE_ARGS) {
        float t = u.rt.z, aspect = u.rt.x / u.rt.y;
        float bass = u.audio.x, high = u.audio.z, level = u.audio.w, kick = u.beat.w;
        float hue = u.m0.x, warp = u.m0.y, zoom = u.m0.z, dens = u.m0.w;
        float glow = u.m1.x, speed = u.m1.y, trails = u.m1.z, strobe = u.m1.w;
        float3 cA = hsv(hue + 0.52, 0.9, 1.0), cB = hsv(hue + 0.88, 0.9, 1.0), cC = hsv(hue + 0.30, 0.85, 1.0);
        float3 col = float3(0.0);
        float hz = 0.12;

        if (p.y > hz) {
            // Floor: a grid running toward the viewer, lifted by the spectrum.
            float d = p.y - hz;
            float z = 1.0 / (d + 0.03);
            float sp = SPECTRUM(clamp(abs(p.x) / aspect, 0.0, 1.0) * 0.8);
            float2 g = float2(p.x * z * 0.55, z * 1.1 + t * (0.5 + 2.5 * speed));
            g.x += sin(g.y * 0.7 + t) * warp * 0.35;
            float2 gf = abs(fract(g) - 0.5);
            float w = 0.035 + z * 0.004;
            float line = smoothstep(w, 0.0, min(gf.x, gf.y));
            float fade = exp(-z * 0.045) * smoothstep(0.0, 0.05, d);
            col += mix(cA, cB, clamp(p.x / aspect * 0.5 + 0.5, 0.0, 1.0)) * line * fade * (0.25 + 0.9 * bass + 0.6 * sp);
        } else {
            // Sky: a fan of lasers from above the stage.
            float2 o = float2(0.0, -1.25);
            float2 v = p - o;
            int beams = 4 + int(dens * 9.0);
            for (int i = 0; i < beams; i++) {
                float fi = float(i);
                float side = (fi / float(beams - 1)) * 2.0 - 1.0;
                float a = side * (0.5 + 0.5 * warp) + sin(t * (0.25 + speed) * (0.6 + hash21(float2(fi, 3.0))) + fi * 1.7) * 0.28;
                float2 dir = float2(sin(a), cos(a));
                float perp = abs(v.x * dir.y - v.y * dir.x);
                float along = dot(v, dir);
                float3 c = (i % 3 == 0) ? cA : ((i % 3 == 1) ? cB : cC);
                float flick = 0.55 + 0.45 * sin(t * 9.0 + fi * 2.3) * high;
                col += c * (0.0022 / (perp + 0.0018)) * step(0.0, along) * exp(-along * 0.28) * (0.25 + level * 0.9) * flick;
            }
        }

        // The spectrum as a line of light along the horizon.
        float sx = clamp(abs(p.x) / aspect, 0.0, 1.0);
        float sh = SPECTRUM(sx * 0.85);
        float dy = p.y - (hz - sh * 0.34);
        col += mix(cC, cA, sx) * (0.004 / (abs(dy) + 0.004)) * (0.3 + sh) * step(dy, 0.05);
        col += cB * (0.0012 / (abs(p.y - hz) + 0.002));

        // Every beat throws a ring out from the horizon.
        float bp = u.beat.x;
        float ring = length(float2(p.x, (p.y - hz) * 1.8));
        col += cA * exp(-pow((ring - bp * 2.6) / 0.03, 2.0)) * pow(1.0 - bp, 2.0) * (0.4 + bass * 1.6);

        // Controls: a glowing orb with rays at each control being moved.
        for (int i = 0; i < 12; i++) {
            float4 s = u.spots[i];
            if (s.z <= 0.001) continue;
            float2 v = p - centred(s.xy, aspect);
            float d = length(v);
            float3 c = hsv(s.w + hue, 0.85, 1.0);
            float rays = pow(abs(sin(atan2(v.y, v.x) * 4.0 + t * 1.5)), 24.0);
            col += c * s.z * (0.012 / (d * d + 0.004) + rays * exp(-d * 2.2) * 0.7);
        }
        // Control events: rings (knobs) and squares (buttons) spreading out.
        for (int i = 0; i < 16; i++) {
            float4 a = u.ripA[i]; float4 b = u.ripB[i];
            if (a.z < 0.0) continue;
            float2 v = p - centred(a.xy, aspect);
            float d = b.y > 0.5 ? max(abs(v.x), abs(v.y)) : length(v);
            float r = a.z * 1.1;
            col += hsv(a.w + hue, 0.85, 1.0) * exp(-pow((d - r) / (0.012 + a.z * 0.02), 2.0)) * b.x * exp(-a.z * 2.2) * 1.6;
        }
        // Notes: a laser straight up from each key.
        for (int i = 0; i < 16; i++) {
            float4 n = u.notes[i];
            if (n.z < 0.0) continue;
            float x = centred(float2(n.x, 0.5), aspect).x;
            float env = (n.w < 0.0 ? 1.0 : exp(-n.w * 5.0)) * (0.5 + 0.5 * exp(-n.z * 3.0)) * n.y;
            float rise = smoothstep(1.0 - n.z * 6.0, 1.2 - n.z * 6.0, p.y);
            col += hsv(hue + 0.3 + n.x * 0.5, 0.8, 1.0) * (0.004 / (abs(p.x - x) + 0.0025)) * env * rise;
        }

        col *= 0.45 + glow * 1.1;
        col += float3(1.0) * strobe * pow(1.0 - bp, 10.0) * 0.8 * (1.0 - u.misc.w);

        // Trails: keep the brightest of the new frame and the fading old one.
        float2 fuv = (uv - 0.5) * (1.0 - 0.004 - 0.03 * kick * zoom) + 0.5;
        float3 old = prev.sample(smp, fuv).rgb * (0.5 + 0.47 * trails);
        return float4(max(col, old), 1.0);
    }
    """#

    static let flow = #"""
    // FLOW: ink carried by a slow current. Every control and note drops colour into it.
    float4 scene(SCENE_ARGS) {
        float aspect = u.rt.x / u.rt.y;
        float bass = u.audio.x, mid = u.audio.y, high = u.audio.z, kick = u.beat.w;
        float hue = u.m0.x, warp = u.m0.y, zoom = u.m0.z, dens = u.m0.w;
        float glow = u.m1.x, speed = u.m1.y, trails = u.m1.z, strobe = u.m1.w;
        float t = u.rt.z * (0.15 + speed * 0.7);

        // The current: the curl of a noise field, so it swirls without sources or sinks.
        float2 q = p * (0.9 + dens * 1.6);
        float e = 0.04;
        float n1 = fbm(q + float2(0.0, e) + t * 0.2), n2 = fbm(q - float2(0.0, e) + t * 0.2);
        float n3 = fbm(q + float2(e, 0.0) + t * 0.2), n4 = fbm(q - float2(e, 0.0) + t * 0.2);
        float2 vel = float2(n1 - n2, n4 - n3) / (2.0 * e) * (0.0012 + 0.006 * warp);
        vel += normalize(p + 1e-4) * kick * 0.006 * (0.3 + zoom);
        for (int i = 0; i < 12; i++) {
            float4 s = u.spots[i];
            if (s.z <= 0.001) continue;
            float2 v = p - centred(s.xy, aspect);
            vel += float2(-v.y, v.x) / (dot(v, v) + 0.06) * s.z * 0.0009;
        }
        float2 suv = uv - vel * float2(1.0 / aspect, 1.0) * 0.5;
        float3 dye = prev.sample(smp, suv).rgb * (0.93 + 0.055 * trails);

        // The music itself: a ribbon shaped by the waveform, coloured across the spectrum.
        float wv = WAVE(uv.x);
        float sp = SPECTRUM(uv.x * 0.8);
        float y0 = sin(uv.x * 5.0 + t * 1.3) * 0.35 + wv * 0.35;
        float ribbon = exp(-pow((p.y - y0) / (0.012 + sp * 0.07), 2.0));
        dye += hsv(hue + 0.55 + uv.x * 0.35 + t * 0.03, 0.75, 1.0) * ribbon * (0.008 + sp * 0.045 + mid * 0.015);
        dye += hsv(hue + 0.02, 0.8, 1.0) * exp(-dot(p, p) * 5.0) * bass * kick * 0.07;
        float tick = floor(u.rt.z * 24.0);
        float2 cell = floor(uv * u.rt.xy / 3.0) + float2(hash21(float2(tick, 1.7)), hash21(float2(3.1, tick))) * 977.0;
        float sparkle = step(0.9992 - high * 0.002, hash21(cell));
        dye += hsv(hue + 0.15 + hash21(cell + 5.0) * 0.5, 0.45, 1.0) * sparkle * high * 0.7;

        for (int i = 0; i < 12; i++) {
            float4 s = u.spots[i];
            if (s.z <= 0.001) continue;
            float2 v = p - centred(s.xy, aspect);
            dye += hsv(s.w + hue, 0.85, 1.0) * exp(-dot(v, v) / 0.006) * s.z * 0.16;
        }
        for (int i = 0; i < 16; i++) {
            float4 a = u.ripA[i]; float4 b = u.ripB[i];
            if (a.z < 0.0) continue;
            float2 v = p - centred(a.xy, aspect);
            float d = length(v);
            dye += hsv(a.w + hue, 0.8, 1.0) * exp(-pow((d - a.z * 0.7) / 0.02, 2.0)) * b.x * exp(-a.z * 2.5) * 0.18;
        }
        for (int i = 0; i < 16; i++) {
            float4 n = u.notes[i];
            if (n.z < 0.0) continue;
            float env = (n.w < 0.0 ? 1.0 : exp(-n.w * 3.0)) * n.y;
            float2 c = float2(centred(float2(n.x, 0.5), aspect).x, 0.95 - min(n.z, 2.5) * 0.55);
            float2 v = p - c;
            dye += hsv(hue + 0.3 + n.x * 0.6, 0.8, 1.0) * exp(-dot(v, v) / 0.004) * env * 0.22;
        }
        dye *= 0.985 + glow * 0.02;
        dye += float3(1.0) * strobe * pow(1.0 - u.beat.x, 10.0) * 0.15 * (1.0 - u.misc.w);
        return float4(min(dye, float3(1.8)), 1.0);
    }
    """#

    static let geo = #"""
    // GEO: one accent colour on black and white geometry that turns with the beat.
    static float ngon(float2 p, float n) {
        float a = atan2(p.x, -p.y), seg = 6.2831853 / n;
        return cos(floor(0.5 + a / seg) * seg - a) * length(p);
    }
    float4 scene(SCENE_ARGS) {
        float t = u.rt.z, aspect = u.rt.x / u.rt.y;
        float bass = u.audio.x, mid = u.audio.y, high = u.audio.z, kick = u.beat.w;
        float hue = u.m0.x, warp = u.m0.y, zoom = u.m0.z, dens = u.m0.w;
        float glow = u.m1.x, speed = u.m1.y, trails = u.m1.z, strobe = u.m1.w;
        float3 accent = hsv(hue + 0.03, 0.9, 1.0);
        float3 col = float3(0.0);
        float bp = u.beat.x, beats = u.misc.y;

        // Turn one step per beat, easing into each step.
        float turn = (beats + 1.0 - pow(1.0 - bp, 4.0)) * 0.3927;
        float2 q = rot(turn * (0.2 + speed)) * p;
        q *= 1.0 + warp * 0.25 * sin(length(p) * 4.0 - t * 2.0);
        float sides = 3.0 + floor(dens * 5.0);
        float d = ngon(q, sides);
        float k = 2.5 + dens * 5.0;
        float band = log(d + 0.02) * k - t * (0.2 + speed * 0.8) - kick * zoom * 0.5;
        float idx = floor(band);
        float f = fract(band);
        float lw = 0.035 + bass * 0.2;
        float line = smoothstep(lw, 0.0, min(f, 1.0 - f));
        float isAccent = step(3.5, fmod(abs(idx), 4.0));
        col += mix(float3(0.85), accent * 1.4, isAccent) * line * (0.35 + 0.65 * smoothstep(0.0, 0.3, d));

        // Alternate rings carry stripes that the highs make shimmer.
        float stripes = step(0.5, fract((q.x + q.y) * (14.0 + dens * 20.0) + t * 0.5));
        col += float3(0.5) * stripes * step(0.5, fmod(abs(idx), 2.0)) * (0.08 + high * 0.35) * (1.0 - line);

        // The waveform as a single hard line through the middle.
        float wy = WAVE(uv.x) * (0.25 + mid * 0.3);
        col += accent * smoothstep(0.012, 0.0, abs(p.y - wy)) * 1.2;

        for (int i = 0; i < 12; i++) {
            float4 s = u.spots[i];
            if (s.z <= 0.001) continue;
            float2 v = p - centred(s.xy, aspect);
            float r = 0.06 + s.z * 0.12;
            float c = smoothstep(0.012, 0.0, abs(length(v) - r));
            float cross = smoothstep(0.006, 0.0, min(abs(v.x), abs(v.y))) * step(length(v), r * 1.6);
            col += mix(float3(1.0), hsv(s.w + hue, 0.9, 1.0), 0.7) * (c + cross * 0.6) * s.z * 1.5;
        }
        for (int i = 0; i < 16; i++) {
            float4 a = u.ripA[i]; float4 b = u.ripB[i];
            if (a.z < 0.0) continue;
            float2 v = rot(a.z * 1.5) * (p - centred(a.xy, aspect));
            float dd = b.y > 0.5 ? max(abs(v.x), abs(v.y)) : ngon(v, 3.0) * 1.4;
            col += mix(float3(1.0), hsv(a.w + hue, 0.9, 1.0), 0.6) * smoothstep(0.012, 0.0, abs(dd - a.z * 0.9)) * b.x * exp(-a.z * 2.0) * 1.5;
        }
        for (int i = 0; i < 16; i++) {
            float4 n = u.notes[i];
            if (n.z < 0.0) continue;
            float x = centred(float2(n.x, 0.5), aspect).x;
            float env = (n.w < 0.0 ? 1.0 : exp(-n.w * 6.0)) * n.y;
            float w = 0.005 + 0.016 * exp(-n.z * 8.0);
            col += accent * smoothstep(w, w * 0.5, abs(p.x - x)) * env * 0.9;
        }

        col *= 0.3 + glow * 0.7;
        // Invert on the beat instead of flashing white.
        float inv = strobe * step(bp, 0.08) * (1.0 - u.misc.w);
        col = mix(col, float3(0.9) - col, inv);
        float3 old = prev.sample(smp, (uv - 0.5) * (1.0 + 0.01 * trails) + 0.5).rgb * (0.1 + 0.6 * trails);
        return float4(max(col, old), 1.0);
    }
    """#

    /// A starting point written into the user's Scenes folder.
    static let template = #"""
    // Your own scene. Edit this file, then press RELOAD in the STAGE tab of Puls.
    //
    // What you have:
    //   uv            position on screen, 0..1, from the top left
    //   p             centred position, y -1..1
    //   u.audio       bass, mid, high, level
    //   u.beat        beat phase, bar phase, bpm, kick
    //   u.m0 / u.m1   macros: HUE WARP ZOOM DENSITY / GLOW SPEED TRAILS STROBE
    //   u.spots[12]   controls being moved: x, y, heat, colour
    //   u.ripA/ripB   control events;  u.notes[16]  notes being played
    //   prev          the frame before;  SPECTRUM(x), WAVE(x)  the sound
    float4 scene(SCENE_ARGS) {
        float aspect = u.rt.x / u.rt.y;
        float3 col = hsv(u.m0.x + length(p) * 0.3 - u.rt.z * 0.05, 0.8, 1.0) * SPECTRUM(length(p) * 0.5) * 0.8;
        for (int i = 0; i < 12; i++) {
            float4 s = u.spots[i];
            float2 v = p - centred(s.xy, aspect);
            col += hsv(s.w, 0.8, 1.0) * s.z * 0.02 / (dot(v, v) + 0.01);
        }
        float3 old = prev.sample(smp, uv).rgb * 0.9;
        return float4(max(col, old), 1.0);
    }
    """#

    static let composite = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 pos [[position]]; float2 uv; };
    struct CUniforms {
        float4 a;   // scene mix, dim, exposure, bloom
        float4 b;   // kick, time, cover scale x, cover scale y
    };

    vertex VOut cvert(uint vid [[vertex_id]]) {
        VOut o;
        float2 p = float2((vid << 1) & 2, vid & 2);
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv = float2(p.x, 1.0 - p.y);
        return o;
    }

    static float3 pick(texture2d<float> ta, texture2d<float> tb, sampler s, float2 uv, float lod, float m) {
        float3 x = ta.sample(s, uv, level(lod)).rgb;
        if (m <= 0.0) return x;
        return mix(x, tb.sample(s, uv, level(lod)).rgb, m);
    }

    fragment float4 cfrag(VOut in [[stage_in]], constant CUniforms& c [[buffer(0)]],
                          texture2d<float> ta [[texture(0)]], texture2d<float> tb [[texture(1)]]) {
        constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float2 uv = (in.uv - 0.5) * c.b.zw + 0.5;
        float2 dir = uv - 0.5;
        float m = c.a.x;
        float ca = c.b.x * 0.006;
        float3 col;
        col.r = pick(ta, tb, s, uv + dir * ca, 0.0, m).r;
        col.g = pick(ta, tb, s, uv, 0.0, m).g;
        col.b = pick(ta, tb, s, uv - dir * ca, 0.0, m).b;
        float3 bloom = pick(ta, tb, s, uv, 2.0, m) * 0.35 + pick(ta, tb, s, uv, 3.5, m) * 0.3
                     + pick(ta, tb, s, uv, 5.0, m) * 0.22 + pick(ta, tb, s, uv, 6.5, m) * 0.13;
        col += bloom * c.a.w;
        col = 1.0 - exp(-col * c.a.z);
        col *= 1.0 - 0.45 * dot(dir, dir);
        float g = fract(sin(dot(in.pos.xy + c.b.y * 60.0, float2(12.9898, 78.233))) * 43758.5453);
        col += (g - 0.5) * 0.012;
        return float4(max(col, 0.0) * c.a.y, 1.0);
    }
    """#
}
