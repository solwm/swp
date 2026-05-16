// Matrix rain background — scrolling pseudo-katakana glyphs over a black
// field, with white-hot heads trailing into green tails.
//
// Knobs worth tweaking:
//   GLYPH_CELL    glyph density in the rain (smaller = denser)
//
// Uniforms supplied by the host (must match `gpu::Uniforms`):
//   uniforms.resolution : vec2<f32>  framebuffer size in physical pixels
//   uniforms.time       : f32        seconds since daemon start

struct Uniforms {
    resolution: vec2<f32>,
    time: f32,
    // Seconds since local midnight — used to render the HH:MM clock in the
    // middle of the screen.
    clock_seconds: f32,
};

@group(0) @binding(0) var<uniform> uniforms: Uniforms;

const PI: f32 = 3.14159265359;
const TAU: f32 = 6.28318530718;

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

const GLYPH_CELL: vec2<f32> = vec2<f32>(0.014, 0.018);

fn matrix_rain(uv: vec2<f32>, time: f32) -> vec3<f32> {
    let cell = floor(uv / GLYPH_CELL);
    let local = fract(uv / GLYPH_CELL);

    let col_seed = hash11(cell.x * 0.137 + 1.7);
    let base_speed = mix(3.0, 9.6, col_seed);
    // Rare "fast lane" columns get up to a 3× boost on top of the baseline.
    // pow skew keeps most columns at boost≈1 so the surge stays exceptional.
    let lane_boost = mix(1.0, 3.0, pow(hash11(cell.x * 0.83 + 5.1), 4.0));
    let speed = base_speed * lane_boost;
    let phase = col_seed * 137.0;

    let trail_len = mix(10.1, 31.7, hash11(cell.x * 0.31 + 3.7));
    let gap = mix(6.0, 28.0, hash11(cell.x * 0.91 + 11.3));
    let period = trail_len + gap;

    // Wrap `time` modulo this column's full cycle (in seconds) before
    // computing `head`. Without this, after ~30 min `time * speed` grows
    // large enough that `head + cell.y` loses cell.y precision in f32 and
    // every cell in the column collapses to the same `wrapped` value —
    // showing up as horizontal stripes of a single static glyph.
    let period_in_time = period / speed;
    let time_wrapped = time - floor(time / period_in_time) * period_in_time;
    let head = time_wrapped * speed + phase;

    // +Y points up in our world, so add cell.y to make the head descend over time.
    let dist = head + cell.y;
    let wrapped = dist - floor(dist / period) * period;

    if (wrapped > trail_len) {
        return vec3<f32>(0.0);
    }

    let t = wrapped / trail_len;

    let change_rate = mix(2.0, 9.0, hash11(cell.x + cell.y * 0.013));
    // Wrap `tick` into a bounded range so `tick * 7` / `tick * 13` stay
    // small. Otherwise after a few hours `tick * 13 + cell.x` rounds to
    // the same float across many cells → identical glyphs in
    // horizontal bands. 1024 cycles ≈ 2 minutes at the slowest
    // change_rate; the glyph identity loop is invisible to the eye.
    let tick_raw = floor(time * change_rate + hash12(cell) * 47.0);
    let tick = tick_raw - floor(tick_raw / 1024.0) * 1024.0;
    let raw = hash12(cell + vec2<f32>(tick * 7.0, tick * 13.0));
    let gi = u32(raw * f32(GLYPH_COUNT)) % GLYPH_COUNT;

    let guv = clamp((local - 0.05) / 0.9, vec2<f32>(0.0), vec2<f32>(1.0));
    let glyph = sample_glyph(gi, guv);

    // Tail body — green falloff along the trail.
    let tail_tint = vec3<f32>(0.10, 1.10, 0.35);
    let body = tail_tint * pow(1.0 - t, 1.7) * 1.4;

    // Head spike — bolder, brighter, green-tinted white-hot core through the
    // glyph silhouette itself.
    let core_tint = vec3<f32>(9.0, 12.0, 10.0);
    let core = core_tint * pow(1.0 - t, 11.0);

    return (body + core) * glyph;
}

// ---------- Clock digits (5x7 dot-matrix font) ----------
//
// Each digit is stored as 7 rows × 5 cols. We pack one row per u32, MSB-
// first so col 0 = bit 4. Row values written in decimal (WGSL lacks binary
// literals); the bit pattern is shown in the comment header per digit.

const DIGIT_ROWS: array<u32, 70> = array<u32, 70>(
    // 0  ·███·   ·   ·███·
    //    █···█    7 rows × 5 cols
    //    █···█    14, 17, 17, 17, 17, 17, 14
    14u, 17u, 17u, 17u, 17u, 17u, 14u,
    // 1  ··█··   ·██··   ··█··   ··█··   ··█··   ··█··   █████
    4u, 12u, 4u, 4u, 4u, 4u, 31u,
    // 2  ·███·   █···█   ····█   ···█·   ··█··   ·█···   █████
    14u, 17u, 1u, 2u, 4u, 8u, 31u,
    // 3  ·███·   █···█   ····█   ··██·   ····█   █···█   ·███·
    14u, 17u, 1u, 6u, 1u, 17u, 14u,
    // 4  ···█·   ··██·   ·█·█·   █··█·   █████   ···█·   ···█·
    2u, 6u, 10u, 18u, 31u, 2u, 2u,
    // 5  █████   █····   █····   ████·   ····█   █···█   ·███·
    31u, 16u, 16u, 30u, 1u, 17u, 14u,
    // 6  ··██·   ·█···   █····   ████·   █···█   █···█   ·███·
    6u, 8u, 16u, 30u, 17u, 17u, 14u,
    // 7  █████   ····█   ···█·   ··█··   ·█···   ·█···   ·█···
    31u, 1u, 2u, 4u, 8u, 8u, 8u,
    // 8  ·███·   █···█   █···█   ·███·   █···█   █···█   ·███·
    14u, 17u, 17u, 14u, 17u, 17u, 14u,
    // 9  ·███·   █···█   █···█   ·████   ····█   ···█·   ·██··
    14u, 17u, 17u, 15u, 1u, 2u, 12u,
);

fn digit_pixel(d: u32, col: u32, row: u32) -> bool {
    if (d >= 10u || col >= 5u || row >= 7u) { return false; }
    let r = DIGIT_ROWS[d * 7u + row];
    // col 0 = leftmost = bit 4 (MSB of the 5-bit row), so col c = bit (4-c).
    return ((r >> (4u - col)) & 1u) == 1u;
}

// Returns 1.0 if `ndc` lies inside a lit pixel of the HH:MM display.
// Layout: 4 digits with a colon between H and M, all centered around (0,0).
fn clock_mask(ndc: vec2<f32>, hh: u32, mm: u32) -> f32 {
    let digit_w: f32 = 0.58;
    let digit_h: f32 = 0.82;
    let gap: f32 = 0.087;
    let colon_w: f32 = 0.155;

    let total = 4.0 * digit_w + 3.0 * gap + colon_w;
    let x0 = -total * 0.5;

    let s0 = x0;
    let s1 = s0 + digit_w + gap;
    let sc = s1 + digit_w + gap;             // colon slot
    let s2 = sc + colon_w + gap;
    let s3 = s2 + digit_w + gap;

    let y_top = digit_h * 0.5;
    let y_bot = -digit_h * 0.5;
    if (ndc.y > y_top || ndc.y < y_bot) { return 0.0; }
    let row_f = (y_top - ndc.y) / digit_h * 7.0;
    if (row_f < 0.0) { return 0.0; }
    let row = u32(row_f);
    if (row >= 7u) { return 0.0; }

    let x = ndc.x;
    var lit: bool = false;
    if (x >= s0 && x < s0 + digit_w) {
        let col = u32((x - s0) / digit_w * 5.0);
        lit = digit_pixel(hh / 10u, col, row);
    } else if (x >= s1 && x < s1 + digit_w) {
        let col = u32((x - s1) / digit_w * 5.0);
        lit = digit_pixel(hh % 10u, col, row);
    } else if (x >= sc && x < sc + colon_w) {
        // Colon: two dots, occupying rows 1-2 and rows 4-5 (vertical pair).
        lit = (row == 1u || row == 2u || row == 4u || row == 5u);
    } else if (x >= s2 && x < s2 + digit_w) {
        let col = u32((x - s2) / digit_w * 5.0);
        lit = digit_pixel(mm / 10u, col, row);
    } else if (x >= s3 && x < s3 + digit_w) {
        let col = u32((x - s3) / digit_w * 5.0);
        lit = digit_pixel(mm % 10u, col, row);
    }

    if (lit) { return 1.0; }
    return 0.0;
}

// ---------- Fragment ----------

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    let aspect = uniforms.resolution.x / max(uniforms.resolution.y, 1.0);

    // in.uv is (0..1) within the viewport, top-left origin.
    // Flip Y so +Y points up.
    var ndc = in.uv * 2.0 - 1.0;
    ndc.y = -ndc.y;
    ndc.x = ndc.x * aspect;

    // Clock mask: inside a lit digit pixel, rain lines are forced toward
    // pure white (luminance pushed up, channels flattened). Outside the
    // mask they keep their normal green-with-white-head look. The background
    // is untouched, so the digit area stays black until a line crosses it.
    let hh = u32(uniforms.clock_seconds / 3600.0) % 24u;
    let mm = u32(uniforms.clock_seconds / 60.0) % 60u;
    let m = clock_mask(ndc, hh, mm);

    var rain = matrix_rain(ndc, uniforms.time);
    // Inside the mask we flatten the rain to white luminance and boost it
    // hard — even the dim tail cells stay above the Reinhard knee, so the
    // white reads cleanly across the full trail length instead of fading
    // back to green after a couple of cells behind the head.
    let lum = max(rain.r, max(rain.g, rain.b));
    let rain_white = vec3<f32>(lum * 30.0);
    rain = mix(rain, rain_white, m);

    var col = rain + vec3<f32>(0.0, 0.006, 0.002);

    // Vignette.
    let v = 1.0 - length(ndc * vec2<f32>(0.48, 0.66));
    col = col * smoothstep(-0.05, 0.75, v);

    // Reinhard-ish tonemap. Surface format is sRGB so we leave gamma to the GPU.
    col = col / (col + vec3<f32>(1.0));

    return vec4<f32>(col, 1.0);
}
