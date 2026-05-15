// Matrix Clockwork — raymarched 3D mechanism whose cog faces are painted
// with scrolling pseudo-katakana rain. Each gear's local coordinates are
// computed before the spin rotation, so the rain stays glued to the cog
// surface and rotates with it. Designed to drop into sol-wallpaper's
// existing single-binding pipeline (resolution + time uniforms only).
//
// Knobs worth tweaking:
//   BASE_SPIN_SPEED          overall mechanism speed
//   GLYPH_CELL               glyph density in the rain (smaller = denser)
//   MARCH_STEPS / SHADOW_STEPS   GPU cost / sharpness tradeoff
//
// Uniforms supplied by the host (must match `gpu::Uniforms`):
//   uniforms.resolution : vec2<f32>  framebuffer size in physical pixels
//   uniforms.time       : f32        seconds since daemon start

struct Uniforms {
    resolution: vec2<f32>,
    time: f32,
    _pad: f32,
};

@group(0) @binding(0) var<uniform> uniforms: Uniforms;

const PI: f32 = 3.14159265359;
const TAU: f32 = 6.28318530718;

const MARCH_STEPS: u32 = 64u;
const SHADOW_STEPS: u32 = 16u;
const BASE_SPIN_SPEED: f32 = 0.22;

// ---------- Vertex (kept compatible with the host's draw(0..3)) ----------

struct VsOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vi: u32) -> VsOut {
    var out: VsOut;
    let x = f32((vi << 1u) & 2u);
    let y = f32(vi & 2u);
    out.pos = vec4<f32>(x * 2.0 - 1.0, 1.0 - y * 2.0, 0.0, 1.0);
    out.uv = vec2<f32>(x, y);
    return out;
}

// ---------- Hash ----------

fn hash11(x: f32) -> f32 {
    return fract(sin(x * 12.9898 + 7.3) * 43758.5453);
}

fn hash12(p: vec2<f32>) -> f32 {
    let h = dot(p, vec2<f32>(127.1, 311.7));
    return fract(sin(h) * 43758.5453);
}

// ---------- Procedural katakana glyphs ----------
//
// 16 glyph templates drawn as up to 4 line segments each, packed as
// vec4(start.xy, end.xy) in a [-1,1]^2 frame. Unused stroke slots use a
// "far" sentinel (10,10,10,10) that never contributes to the min().
// Shapes are stylised, not literal kana, but they pick up the right
// stroke vocabulary — horizontals, verticals, hooks, diagonals — so the
// rain reads as Japanese-ish at a glance.

const GLYPH_COUNT: u32 = 16u;
const STROKES_PER_GLYPH: u32 = 4u;

const GLYPHS: array<vec4<f32>, 64> = array<vec4<f32>, 64>(
    // 0 — two horizontals (二)
    vec4<f32>(-0.6,  0.4,  0.6,  0.4),
    vec4<f32>(-0.6, -0.4,  0.6, -0.4),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 1 — three horizontals (三)
    vec4<f32>(-0.6,  0.55,  0.55,  0.55),
    vec4<f32>(-0.55, 0.0,   0.6,   0.0),
    vec4<f32>(-0.5, -0.55,  0.6,  -0.55),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 2 — open box (ロ)
    vec4<f32>(-0.5,  0.55,  0.5,   0.55),
    vec4<f32>(-0.5, -0.55,  0.5,  -0.55),
    vec4<f32>(-0.5,  0.55, -0.5,  -0.55),
    vec4<f32>( 0.5,  0.55,  0.5,  -0.55),

    // 3 — two diagonals (ハ)
    vec4<f32>(-0.1,  0.55, -0.55, -0.55),
    vec4<f32>( 0.1,  0.55,  0.55, -0.55),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 4 — slanted with branch (イ)
    vec4<f32>( 0.15, 0.55, -0.4, -0.55),
    vec4<f32>(-0.05,-0.1,   0.5, -0.45),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 5 — vertical + side stroke (ト)
    vec4<f32>(-0.1,  0.55, -0.1, -0.55),
    vec4<f32>(-0.1,  0.1,   0.5,  0.25),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 6 — cross with descender (ナ-like)
    vec4<f32>(-0.55, 0.3,   0.55, 0.3),
    vec4<f32>( 0.05, 0.55,  0.05,-0.1),
    vec4<f32>( 0.05,-0.1,  -0.35,-0.55),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 7 — T with descender (テ)
    vec4<f32>(-0.55, 0.55,  0.55, 0.55),
    vec4<f32>(-0.5,  0.1,   0.5,  0.1),
    vec4<f32>( 0.15, 0.1,  -0.2, -0.55),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 8 — bracket (コ)
    vec4<f32>(-0.5,  0.5,   0.5,  0.5),
    vec4<f32>( 0.5,  0.5,   0.5, -0.5),
    vec4<f32>(-0.5, -0.5,   0.5, -0.5),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 9 — hook (ク)
    vec4<f32>(-0.5,  0.5,   0.5,  0.5),
    vec4<f32>( 0.5,  0.5,  -0.45,-0.5),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 10 — three dashes (シ)
    vec4<f32>(-0.5,  0.45, -0.25, 0.55),
    vec4<f32>(-0.5,  0.0,  -0.25, 0.1),
    vec4<f32>(-0.55,-0.4,   0.5, -0.5),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 11 — diagonal (ノ)
    vec4<f32>( 0.45, 0.55, -0.45,-0.55),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 12 — two verticals + hook (リ)
    vec4<f32>(-0.3,  0.5,  -0.3, -0.25),
    vec4<f32>( 0.3,  0.5,   0.3, -0.45),
    vec4<f32>( 0.3, -0.45,  0.0, -0.55),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 13 — X (メ)
    vec4<f32>(-0.5,  0.5,   0.5, -0.5),
    vec4<f32>(-0.45,-0.5,   0.5,  0.4),
    vec4<f32>( 0.25, 0.55,  0.55, 0.25),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 14 — E-like
    vec4<f32>(-0.05, 0.55, -0.05,-0.55),
    vec4<f32>(-0.5,  0.3,   0.5,  0.3),
    vec4<f32>(-0.5, -0.3,   0.5, -0.3),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),

    // 15 — caret (ヘ)
    vec4<f32>(-0.55,-0.2,   0.0,  0.45),
    vec4<f32>( 0.0,  0.45,  0.55,-0.25),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
    vec4<f32>(10.0, 10.0, 10.0, 10.0),
);

fn sd_segment(p: vec2<f32>, a: vec2<f32>, b: vec2<f32>) -> f32 {
    let ba = b - a;
    let lensq = dot(ba, ba);
    if (lensq < 1e-5) { return 1e9; }
    let pa = p - a;
    let h = clamp(dot(pa, ba) / lensq, 0.0, 1.0);
    return length(pa - ba * h);
}

// uv in [0,1]^2. Returns ~1 inside a stroke, ~0 outside (antialiased).
fn sample_glyph(idx: u32, uv: vec2<f32>) -> f32 {
    let safe_idx = idx % GLYPH_COUNT;
    let p = (uv - 0.5) * 1.8;
    var d: f32 = 1e9;
    let base = safe_idx * STROKES_PER_GLYPH;
    for (var i: u32 = 0u; i < STROKES_PER_GLYPH; i = i + 1u) {
        let s = GLYPHS[base + i];
        d = min(d, sd_segment(p, s.xy, s.zw));
    }
    let thickness = 0.085;
    return smoothstep(thickness, thickness - 0.045, d);
}

// ---------- Matrix rain ----------

const GLYPH_CELL: vec2<f32> = vec2<f32>(0.055, 0.075);

fn matrix_rain(uv: vec2<f32>, time: f32) -> vec3<f32> {
    let cell = floor(uv / GLYPH_CELL);
    let local = fract(uv / GLYPH_CELL);

    let col_seed = hash11(cell.x * 0.137 + 1.7);
    let speed = mix(2.5, 8.0, col_seed);
    let phase = col_seed * 137.0;
    let head = time * speed + phase;

    let trail_len = mix(7.0, 22.0, hash11(cell.x * 0.31 + 3.7));
    let gap = mix(6.0, 28.0, hash11(cell.x * 0.91 + 11.3));
    let period = trail_len + gap;

    let dist = head - cell.y;
    let wrapped = dist - floor(dist / period) * period;

    if (wrapped > trail_len) {
        return vec3<f32>(0.0);
    }

    let t = wrapped / trail_len;
    let bright = pow(1.0 - t, 1.7);

    let change_rate = mix(2.0, 9.0, hash11(cell.x + cell.y * 0.013));
    let tick = floor(time * change_rate + hash12(cell) * 47.0);
    let raw = hash12(cell + vec2<f32>(tick * 7.0, tick * 13.0));
    let gi = u32(raw * f32(GLYPH_COUNT)) % GLYPH_COUNT;

    let guv = clamp((local - 0.05) / 0.9, vec2<f32>(0.0), vec2<f32>(1.0));
    let glyph = sample_glyph(gi, guv);

    let head_tint = vec3<f32>(0.85, 1.0, 0.92);
    let tail_tint = vec3<f32>(0.05, 0.95, 0.25);
    let tint = mix(head_tint, tail_tint, smoothstep(0.0, 0.18, t));

    return tint * glyph * bright;
}

// ---------- SDF primitives ----------

fn rot_y(p: vec3<f32>, a: f32) -> vec3<f32> {
    let c = cos(a); let s = sin(a);
    return vec3<f32>(c * p.x + s * p.z, p.y, -s * p.x + c * p.z);
}

fn rot_x(p: vec3<f32>, a: f32) -> vec3<f32> {
    let c = cos(a); let s = sin(a);
    return vec3<f32>(p.x, c * p.y - s * p.z, s * p.y + c * p.z);
}

fn sd_cyl(p: vec3<f32>, r: f32, h: f32) -> f32 {
    let d = vec2<f32>(length(p.xz) - r, abs(p.y) - h);
    return min(max(d.x, d.y), 0.0) + length(max(d, vec2<f32>(0.0)));
}

fn sd_gear(p: vec3<f32>, radius: f32, bore: f32, thickness: f32, teeth: f32, tooth_h: f32) -> f32 {
    let r = length(p.xz);
    let ang = atan2(p.z, p.x);
    let tri = abs(fract(ang * teeth / TAU) - 0.5) * 2.0;
    let tooth_r = radius + tooth_h * (smoothstep(0.05, 0.95, tri) - 0.5);
    let d = vec2<f32>(r - tooth_r, abs(p.y) - thickness);
    let outer = min(max(d.x, d.y), 0.0) + length(max(d, vec2<f32>(0.0)));
    let inner = sd_cyl(p, bore, thickness * 2.5);
    return max(outer, -inner);
}

// ---------- Scene ----------

struct Hit {
    d: f32,
    mat: u32,
    local_p: vec3<f32>,
    thickness: f32,
};

fn closer(a: Hit, b: Hit) -> Hit {
    if (a.d < b.d) { return a; }
    return b;
}

fn make_cog(pw: vec3<f32>, center: vec3<f32>, spin: f32,
            radius: f32, bore: f32, thickness: f32, teeth: f32, tooth_h: f32) -> Hit {
    let lp = rot_y(pw - center, spin);
    var h: Hit;
    h.d = sd_gear(lp, radius, bore, thickness, teeth, tooth_h);
    h.mat = 1u;
    h.local_p = lp;
    h.thickness = thickness;
    return h;
}

fn scene(p: vec3<f32>) -> Hit {
    let pw = rot_x(p, 0.42);
    let base_spin = uniforms.time * BASE_SPIN_SPEED;

    let g0 = make_cog(pw, vec3<f32>( 0.00,  0.00,  0.00),  base_spin,
                       1.35, 0.18, 0.16, 26.0, 0.11);
    let g1 = make_cog(pw, vec3<f32>( 1.95,  0.00,  0.25), -base_spin * (1.35 / 0.65),
                       0.65, 0.12, 0.14, 14.0, 0.09);
    let g2 = make_cog(pw, vec3<f32>(-1.75, -0.55, -0.45), -base_spin * (1.35 / 0.95),
                       0.95, 0.16, 0.15, 18.0, 0.10);
    let g3 = make_cog(pw, vec3<f32>( 0.55,  1.30, -1.65),  base_spin * 0.55,
                       1.10, 0.20, 0.18, 22.0, 0.12);
    let g4 = make_cog(pw, vec3<f32>( 2.30, -1.05, -1.10), -base_spin * 1.7,
                       0.45, 0.10, 0.12, 12.0, 0.08);

    var ax: Hit;
    ax.d = sd_cyl(pw, 0.09, 0.45);
    ax.mat = 2u;
    ax.local_p = pw;
    ax.thickness = 0.45;

    var h = closer(g0, g1);
    h = closer(h, g2);
    h = closer(h, g3);
    h = closer(h, g4);
    h = closer(h, ax);
    return h;
}

fn scene_d(p: vec3<f32>) -> f32 { return scene(p).d; }

fn calc_normal(p: vec3<f32>) -> vec3<f32> {
    let e = vec2<f32>(0.0015, 0.0);
    return normalize(vec3<f32>(
        scene_d(p + e.xyy) - scene_d(p - e.xyy),
        scene_d(p + e.yxy) - scene_d(p - e.yxy),
        scene_d(p + e.yyx) - scene_d(p - e.yyx),
    ));
}

fn soft_shadow(ro: vec3<f32>, rd: vec3<f32>) -> f32 {
    var t = 0.05;
    var res = 1.0;
    for (var i: u32 = 0u; i < SHADOW_STEPS; i = i + 1u) {
        let d = scene_d(ro + rd * t);
        if (d < 0.001) { return 0.18; }
        res = min(res, 12.0 * d / t);
        t = t + clamp(d, 0.03, 0.4);
        if (t > 5.5) { break; }
    }
    return clamp(res, 0.18, 1.0);
}

// ---------- Fragment ----------

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    let aspect = uniforms.resolution.x / max(uniforms.resolution.y, 1.0);

    // in.uv is (0..1) within the viewport, top-left origin.
    // Flip Y so +Y points up in our world frame.
    var ndc = in.uv * 2.0 - 1.0;
    ndc.y = -ndc.y;
    ndc.x = ndc.x * aspect;

    // Cinematic camera drift.
    let ct = uniforms.time * 0.06;
    let cam = vec3<f32>(sin(ct) * 0.55, 0.45 + sin(ct * 0.7) * 0.18, 5.6 + cos(ct * 0.4) * 0.3);
    let look_at = vec3<f32>(0.0, 0.0, 0.0);
    let fwd = normalize(look_at - cam);
    let right = normalize(cross(fwd, vec3<f32>(0.0, 1.0, 0.0)));
    let up = cross(right, fwd);
    let rd = normalize(fwd * 1.55 + right * ndc.x + up * ndc.y);

    // March.
    var t = 0.0;
    var hit = false;
    var sh: Hit;
    for (var i: u32 = 0u; i < MARCH_STEPS; i = i + 1u) {
        let p = cam + rd * t;
        let h = scene(p);
        if (h.d < 0.0015) {
            sh = h;
            hit = true;
            break;
        }
        if (t > 28.0) { break; }
        t = t + h.d * 0.9;
    }

    var col = vec3<f32>(0.0);

    if (hit) {
        let p = cam + rd * t;
        let n = calc_normal(p);
        let lp = sh.local_p;

        var surface: vec3<f32>;

        if (sh.mat == 1u) {
            // Face-vs-rim mask from local Y (cog axes are local +Y).
            let faceness = smoothstep(sh.thickness * 0.55, sh.thickness * 0.95, abs(lp.y));

            // Coords live in the cog's local frame → rain rotates with the cog.
            let face_uv = vec2<f32>(lp.x, lp.z) * 0.55;
            let rain = matrix_rain(face_uv, uniforms.time);

            // Soft radial mask so rain fades just before the toothed rim.
            let r = length(lp.xz);
            let face_mask = 1.0 - smoothstep(0.85, 1.0, r / 1.6);

            let rim = vec3<f32>(0.03, 0.09, 0.05);
            surface = mix(rim, rain * 1.7 * face_mask, faceness);
            surface = surface + vec3<f32>(0.004, 0.030, 0.012);
        } else {
            // axle: cool dark steel with a faint green wash
            surface = vec3<f32>(0.07, 0.11, 0.085);
        }

        let key_dir = normalize(vec3<f32>(0.45, 0.85, 0.55));
        let diff = clamp(dot(n, key_dir), 0.0, 1.0);
        let sh_factor = soft_shadow(p + n * 0.01, key_dir);
        let fres = pow(1.0 - clamp(dot(n, -rd), 0.0, 1.0), 3.5);
        let amb = 0.22;

        col = surface * (amb + diff * 0.7 * sh_factor);
        col = col + vec3<f32>(0.10, 0.55, 0.22) * fres * 0.35;

        let fog = 1.0 - exp(-t * 0.055);
        col = mix(col, vec3<f32>(0.0, 0.018, 0.006), fog);
    } else {
        // Background — faint, slower rain so the void isn't dead.
        let bg_uv = vec2<f32>(ndc.x, ndc.y) * 1.4;
        col = matrix_rain(bg_uv, uniforms.time * 0.6) * 0.22;
        col = col + vec3<f32>(0.0, 0.010, 0.003);
    }

    // Vignette.
    let v = 1.0 - length(ndc * vec2<f32>(0.48, 0.66));
    col = col * smoothstep(-0.05, 0.75, v);

    // Reinhard-ish tonemap. Surface format is sRGB so we leave gamma to the GPU.
    col = col / (col + vec3<f32>(1.0));

    return vec4<f32>(col, 1.0);
}
