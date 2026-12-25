/// The liquid's shaders. Compiled when the show is prepared rather than by
/// Xcode: a `.metal` file needs the separate Metal toolchain on every Mac
/// and runner that builds the app, for something that runs once a year.
///
/// Shapes are a 2D distance field, words and drops melted together. Solving
/// a Poisson equation over the field blows it up into a surface, which makes
/// a circle an exact sphere and a letter a balloon of its own width. The
/// screen is 1 high in every shader, x is 0 in the middle and y goes down.
/// Colours are linear and premultiplied; where alpha is 0 the desktop shows.
nonisolated enum LiquidShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);

    struct Field { float4 a, b, notch, poke; float2 shows; float aspect, time, goo, wobble, split; int balls; };
    struct Solve { float h; float isFirst; };
    struct Scene { float4 ring, halo, wave; float2 outside, inside; float aspect, time, seedA, seedB; int booms; };
    struct Shade { float4 base, f0, key, tint; float2 look, texel; float aspect, time, pixel, film, shadow, wrap, metal; int ripples, booms; };
    struct Finish { float2 size; float time, glow, grain; };
    struct Glow { float2 texel; float amount; };

    struct Screen { float4 position [[position]]; float2 v; };

    vertex Screen screen(uint i [[vertex_id]]) {
        float2 p = float2((i << 1) & 2, i & 2);
        return { float4(p * 2 - 1, 0, 1), float2(p.x, 1 - p.y) };
    }

    static float2 world(float2 v, float aspect) { return float2((v.x - .5) * aspect, v.y); }
    static float2 onScreen(float2 p, float aspect) { return float2(p.x / aspect + .5, p.y); }
    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * f * (f * (f * 6 - 15) + 10);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
    }
    static float fbm(float2 p) {
        float s = 0, a = .5;
        for (int i = 0; i < 4; i++) { s += a * noise(p); p = float2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y) + 7; a *= .5; }
        return s;
    }

    // MARK: Words

    // The squared distance to the nearest inked pixel in x and to the nearest empty one in y, one axis at a time.
    kernel void distanceColumns(texture2d<float> mask [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],
                                uint2 at [[thread_position_in_grid]]) {
        float2 best = 1e10;
        for (uint y = 0; y < mask.get_height(); y++) {
            float ink = mask.read(uint2(at.x, y)).r, d = float(y) - float(at.y);
            // Half inked pixels put the edge between two pixels.
            float outer = ink <= 0 ? 1e5 : max(0.0, .5 - ink) * (ink < 1), inner = ink >= 1 ? 1e5 : max(0.0, ink - .5);
            best = min(best, d * d + float2(outer * outer, inner * inner));
        }
        to.write(float4(best, 0, 0), at);
    }
    kernel void distanceRows(texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],
                             uint2 at [[thread_position_in_grid]]) {
        float2 best = 1e10;
        for (uint x = 0; x < from.get_width(); x++) {
            float d = float(x) - float(at.x);
            best = min(best, d * d + from.read(uint2(x, at.y)).rg);
        }
        to.write((sqrt(best.x) - sqrt(best.y)) / from.get_width(), at);
    }

    // MARK: Shape

    // place is the middle, the width and how much of the word has melted away, right of the split only.
    static float word(texture2d<float> field, float4 place, float2 p, float split) {
        float2 q = (p - place.xy) / place.z, t = float2(q.x + .5, q.y * 2 + .5), c = clamp(t, .004, .996);
        return field.sample(smooth, c, level(0)).r * place.z + length((t - c) * float2(1, .5)) * place.z
            + place.w * smoothstep(split - .012, split + .012, p.x);
    }
    kernel void field(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]],
                      texture2d<float, access::write> to [[texture(2)]],
                      constant Field &u [[buffer(0)]], constant float4 *balls [[buffer(1)]], uint2 at [[thread_position_in_grid]]) {
        float2 p = world((float2(at) + .5) / float2(to.get_width(), to.get_height()), u.aspect);
        float2 w = p + u.wobble * float2(noise(p * 5 + float2(u.time * .7, 3)) - .5, noise(p * 5 + float2(9, u.time * .7)) - .5);
        float sum = 0, near = 1e3, k = u.goo;
        #define MELT(D) { float d = D; near = min(near, d); sum += exp(clamp(-d / k, -60.0, 60.0)); }
        if (u.shows.x > 0) MELT(word(a, u.a, w, u.split))
        if (u.shows.y > 0) MELT(word(b, u.b, w, u.split))
        for (int i = 0; i < u.balls; i++) MELT(length(p - balls[i].xy) - balls[i].z)
        if (u.notch.z > 0) {
            float2 q = abs(p - float2(u.notch.x, 0)) - u.notch.zw + .012;
            MELT(length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - .012)
        }
        float d = sum > 0 ? -k * log(sum) : near;
        float2 poked = p - u.poke.xy;
        d -= u.poke.z * exp(-dot(poked, poked) * 90) * smoothstep(.07, 0.0, d);
        to.write(near > k * 40 ? near : d, at);
    }
    kernel void solve(texture2d<float> field [[texture(0)]], texture2d<float> from [[texture(1)]],
                      texture2d<float, access::write> to [[texture(2)]],
                      constant Solve &u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
        uint2 size = uint2(to.get_width(), to.get_height());
        float2 v = (float2(at) + .5) / float2(size);
        float inside = clamp(.5 - field.sample(smooth, v, level(0)).r / u.h, 0.0, 1.0);
        if (inside <= 0) { to.write(0, at); return; }
        if (u.isFirst > .5) { to.write(inside * from.sample(smooth, v, level(0)).r, at); return; }
        uint2 low = uint2(max(int2(at) - 1, 0)), high = min(at + 1, size - 1);
        float sum = from.read(uint2(high.x, at.y)).r + from.read(uint2(low.x, at.y)).r
            + from.read(uint2(at.x, high.y)).r + from.read(uint2(at.x, low.y)).r;
        to.write(inside * (sum * .25 + u.h * u.h), at);
    }

    // MARK: Light

    static float3 toLab(float3 c) {
        float3 l = pow(float3(dot(c, float3(.4122, .5363, .0515)), dot(c, float3(.2119, .6807, .1074)), dot(c, float3(.0883, .2817, .63))), 1.0 / 3);
        return float3(.2105 * l.x + .7936 * l.y - .0041 * l.z, 1.978 * l.x - 2.4286 * l.y + .4506 * l.z, .026 * l.x + .7828 * l.y - .8087 * l.z);
    }
    static float3 fromLab(float3 c) {
        float3 l = float3(c.x + .3963 * c.y + .2158 * c.z, c.x - .1056 * c.y - .0639 * c.z, c.x - .0895 * c.y - 1.2915 * c.z);
        l = l * l * l;
        return float3(4.0767 * l.x - 3.3077 * l.y + .231 * l.z, -1.2685 * l.x + 2.6098 * l.y - .3413 * l.z, -.0042 * l.x - .7034 * l.y + 1.7076 * l.z);
    }
    // Big soft lamps that drift behind frosted glass. Alpha is how much of the desktop they cover.
    static float4 lamps(float2 p, constant float4 *colors, float seed, float time) {
        float t = time * .22; float2 q = p - float2(0, .5);
        q += .10 * float2(sin(q.y * 3.1 + t + seed), cos(q.x * 2.6 - t * .8 + seed * 2));
        q += .055 * float2(sin(q.y * 6.3 - t * 1.4 + seed * 3), cos(q.x * 5.7 + t * 1.1));
        float3 sum = 0; float cover = 0;
        for (int i = 0; i < 5; i++) {
            float f = i, angle = f * 2.39996 + seed * 2 + t * (.5 + .13 * f) * (i % 2 ? -1 : 1), r = .40 - .035 * f;
            float2 from = q - float2(cos(angle) * (.34 + .13 * f) * 1.15, sin(angle) * (.16 + .07 * f));
            float g = exp(-dot(from, from) / (r * r));
            sum += toLab(colors[i].rgb) * g; cover += g;
        }
        return float4(max(fromLab(sum / max(cover, 1e-4)), 0.0) * (.78 + .80 * smoothstep(.25, 1.7, cover)), smoothstep(.03, .75, cover));
    }
    // colors holds the lamps from before the wave and then the ones it brings. outside and inside are what the
    // light does on either side of it: x is how far it floods the desktop and y how bright the desktop stays.
    fragment float4 scene(Screen in [[stage_in]], constant Scene &u [[buffer(0)]], constant float4 *colors [[buffer(1)]],
                          constant float4 *booms [[buffer(2)]]) {
        float2 p = world(in.v, u.aspect);
        float d = length(p - u.wave.xy); float2 way = (p - u.wave.xy) / max(d, 1e-3);
        float edge = u.wave.z + (.16 * noise(way * 1.7 + u.time * .4) + .07 * noise(way * 4 + 9) - .11) * smoothstep(0.0, .5, u.wave.z);
        float inside = smoothstep(edge, edge - u.wave.w, d);
        float2 set = mix(u.outside.xy, u.inside.xy, inside);
        float4 light = mix(lamps(p, colors, u.seedA, u.time), lamps(p, colors + 5, u.seedB, u.time), inside);
        light.rgb = max(mix(float3(dot(light.rgb, float3(.3, .6, .1))), light.rgb, 1.12), 0.0) * 1.05;
        float cover = min(set.x, 1.0) * mix(light.a, 1.0, clamp(set.x - 1, 0.0, 1.0));
        float3 c = light.rgb * cover;
        float band = (d - edge) / max(u.wave.w, .02);
        c += u.ring.rgb * (exp(-band * band * 9) + .35 * exp(-band * band * 1.2));
        float2 h = (p - u.halo.xy) * float2(1, 1.25); float glow = dot(h, h) / (u.halo.z * u.halo.z);
        c += mix(colors[5].rgb, colors[6].rgb, .5 + .5 * sin(p.x * 9 + u.time)) * exp(-glow) * u.halo.w + colors[8].rgb * exp(-glow * 7) * u.halo.w * 1.4;
        for (int i = 0; i < u.booms; i++) {
            float2 q = p - float2(booms[i * 2].x, booms[i * 2].y + .12); float r = dot(q, q);
            c += booms[i * 2 + 1].rgb * booms[i * 2].w * (.24 * exp(-r * 6) + .7 * exp(-r * 70));
        }
        return float4(c, 1 - (1 - cover) * set.y);
    }

    // MARK: Sparks

    struct SparkPoint { float4 position [[position]]; float2 q; float3 color; };
    struct Spark { float4 line, color; };

    // A quad from where the spark was to where it is.
    vertex SparkPoint sparkVertex(uint i [[vertex_id]], uint n [[instance_id]], constant Spark *sparks [[buffer(0)]], constant float &aspect [[buffer(1)]]) {
        Spark s = sparks[n]; float2 k = float2(i & 1, float((i >> 1) & 1) * 2 - 1);
        float2 a = s.line.xy, b = s.line.zw, d = b - a; float l = length(d); d = l > 1e-6 ? d / l : float2(0, 1);
        float2 p = mix(a - d * s.color.w, b + d * s.color.w, k.x) + float2(-d.y, d.x) * k.y * s.color.w * 1.6;
        return { float4(p.x / aspect * 2, 1 - p.y * 2, 0, 1), float2(k.x, k.y * 1.6), s.color.rgb };
    }
    fragment float4 sparkFragment(SparkPoint in [[stage_in]]) {
        float a = (exp(-in.q.y * in.q.y * 9) + .25 * exp(-in.q.y * in.q.y * 2.2)) * smoothstep(0.0, 1.0, in.q.x);
        return float4(in.color * a, 0);
    }

    // MARK: Liquid

    static float4 cubic(float x) {
        float4 n = float4(1, 2, 3, 4) - x, s = n * n * n; float a = s.x, b = s.y - 4 * s.x, c = s.z - 4 * s.y + 6 * s.x;
        return float4(a, b, c, 6 - a - b - c) / 6;
    }
    // Bicubic, or the surface shows the pixels of the half size field it is made of.
    static float bicubic(texture2d<float> t, float2 v, float2 texel) {
        float2 c = v / texel - .5, f = fract(c); c -= f;
        float4 x = cubic(f.x), y = cubic(f.y), q = c.xxyy + float4(-.5, 1.5, -.5, 1.5);
        float4 s = float4(x.x + x.y, x.z + x.w, y.x + y.y, y.z + y.w), e = (q + float4(x.y, x.w, y.y, y.w) / s) * texel.xxyy;
        float a = s.x / (s.x + s.y), b = s.z / (s.z + s.w);
        return mix(mix(t.sample(smooth, e.yw, level(0)).r, t.sample(smooth, e.xw, level(0)).r, a),
                   mix(t.sample(smooth, e.yz, level(0)).r, t.sample(smooth, e.xz, level(0)).r, a), b);
    }
    static float box(float2 p, float2 middle, float2 reach, float angle, float radius, float soft) {
        p -= middle; p = float2(cos(angle) * p.x - sin(angle) * p.y, sin(angle) * p.x + cos(angle) * p.y);
        float2 q = abs(p) - reach + radius;
        return smoothstep(soft, -soft, length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius);
    }
    static float3 behind(texture2d<float> scene, float2 p, float aspect) {
        return scene.sample(smooth, clamp(onScreen(p, aspect), .01, .99), level(6.5)).rgb;
    }
    // The studio around the liquid, in a flat map where the front half is the unit disc.
    static float3 studio(float3 r, float2 p, constant Shade &u, texture2d<float> scene) {
        float2 q = r.xy / (1 + max(r.z, -.96)) + u.look; float s = .014, m = length(q);
        float3 c = u.key.rgb * box(q, float2(-.30, .66), float2(.60, .20), .30, .09, s) * (5 + 4 * smoothstep(-.8, .1, q.x));
        c += u.key.rgb * box(q, float2(.86, -.02), float2(.075, .40), -.26, .07, s * 2.5) * 2.4;
        float3 around = behind(scene, p + float2(q.x, -q.y) * .30, u.aspect);
        c += around * (smoothstep(.95, 3.0, m) * u.wrap + .10 * smoothstep(.1, -1.1, q.y) * u.wrap);
        // Metal needs something to mirror everywhere: a bright sky, a dark horizon and a lit floor.
        float y = q.y - .22 * q.x;
        float3 sky = u.key.rgb * (.06 + 1.05 * pow(smoothstep(.0, 1.25, y), 1.5)) + around * .25;
        float3 ground = u.tint.rgb * (.02 + .42 * smoothstep(-.1, -1.5, y)) + around * .35;
        return c + u.metal * mix(ground, sky, smoothstep(-.03, .07, y)) * (1 - .8 * smoothstep(.62, 0.0, m));
    }
    static float3 thinFilm(float c, float depth) {
        float s = sqrt(1 - (1 - c * c) / 2.1);
        return .5 - .5 * cos(4 * M_PI_F * 1.45 * depth * s / float3(650, 532, 450));
    }
    fragment float4 shade(Screen in [[stage_in]], texture2d<float> scene [[texture(0)]], texture2d<float> field [[texture(1)]],
                          texture2d<float> height [[texture(2)]], constant Shade &u [[buffer(0)]],
                          constant float4 *ripples [[buffer(1)]], constant float4 *booms [[buffer(2)]]) {
        float2 v = in.v, p = world(v, u.aspect);
        float cover = clamp(.5 - bicubic(field, v, u.texel) / u.pixel, 0.0, 1.0);
        float4 back = scene.sample(smooth, v, level(0));
        float shade = smoothstep(.16, -.10, field.sample(smooth, onScreen(p + float2(-.012, -.055), u.aspect), level(0)).r);
        float dim = 1 - u.shadow * shade * shade;
        back = float4(back.rgb * dim, 1 - (1 - back.a) * dim);
        if (cover <= 0) return back;

        float2 e = u.texel;
        float2 g = float2(bicubic(height, v + float2(e.x, 0), e) - bicubic(height, v - float2(e.x, 0), e),
                          bicubic(height, v - float2(0, e.y), e) - bicubic(height, v + float2(0, e.y), e)) / (2 * e.y);
        float h = sqrt(max(bicubic(height, v, e), 1e-7));
        // A slow swell inside the liquid, and rings from whatever just hit it.
        float t = u.time * .5;
        float2 swell = float2(fbm(p * 3.2 + float2(t, 1.7)) - fbm(p * 3.2 + float2(t + .35, 1.7)),
                              fbm(p * 3.2 + float2(4, t)) - fbm(p * 3.2 + float2(4, t + .35)));
        float3 n = float3(-g, 2 * h); n /= max(length(n), 1e-6);
        n.xy += swell * .55 * smoothstep(0.0, .05, h);
        for (int i = 0; i < u.ripples; i++) {
            float2 q = p - ripples[i].xy; float r = length(q), age = ripples[i].z;
            float w = sin((r - age * .85) * 46) * exp(-abs(r - age * .85) * 9) * exp(-age * 2.1) * ripples[i].w;
            n.xy += float2(q.x, -q.y) / max(r, .02) * w;
        }
        n = normalize(n);
        float3 r = reflect(float3(0, 0, -1), n); float facing = clamp(n.z, 0.0, 1.0);
        float3 light = studio(r, p, u, scene);
        for (int i = 0; i < u.booms; i++) {
            float4 boom = booms[i * 2]; float q = max(dot(r, normalize(float3(boom.x - p.x, p.y - boom.y, boom.z))), 0.0);
            light += booms[i * 2 + 1].rgb * (pow(q, 90) * 9 + pow(q, 9) * .55) * boom.w;
        }
        float3 mirror = u.f0.rgb + (1 - u.f0.rgb) * pow(1 - facing, 5);
        float3 film = thinFilm(facing, 330 + 260 * fbm(p * 1.6 + swell * 2 + float2(u.time * .05, 0)) + 190 * (1 - facing));
        float3 body = u.base.rgb * (.25 + .9 * max(0.0, dot(n, normalize(float3(-.4, .8, .5)))));
        float3 ink = body + light * mirror * mix(float3(1), .3 + 1.5 * film, u.film * smoothstep(1.0, .35, facing));
        // The notch is black and so is what comes out of it.
        ink *= smoothstep(.02, .16, p.y);
        return mix(back, float4(ink, 1), cover);
    }

    // MARK: Glow and output

    fragment float4 glowDown(Screen in [[stage_in]], texture2d<float> from [[texture(0)]], constant Glow &u [[buffer(0)]]) {
        float2 v = in.v; float3 c = from.sample(smooth, v, level(0)).rgb * 4;
        for (int i = 0; i < 4; i++) c += from.sample(smooth, v + u.texel * float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1), level(0)).rgb;
        c /= 8;
        if (u.amount > 0) c *= smoothstep(u.amount, u.amount * 2.4, max(c.r, max(c.g, c.b)));
        return float4(min(c, 30), 1);
    }
    fragment float4 glowUp(Screen in [[stage_in]], texture2d<float> from [[texture(0)]], constant Glow &u [[buffer(0)]]) {
        float2 v = in.v; float3 c = 0;
        for (int i = 0; i < 4; i++) {
            float s = i & 1 ? 1 : -1;
            c += from.sample(smooth, v + u.texel * (i & 2 ? float2(2 * s, 0) : float2(0, 2 * s)), level(0)).rgb;
            c += 2 * from.sample(smooth, v + u.texel * float2(s, i & 2 ? 1 : -1), level(0)).rgb;
        }
        return float4(c / 12 * u.amount, 1);
    }
    static float3 tone(float3 x) {
        x = max(x, 0.0); float m = max(x.r, max(x.g, x.b)), k = m <= .8 ? 1 : (.8 + .2 * (1 - exp(-(m - .8) / .55))) / m;
        return mix(x * k, float3(min(m * k, 1.0)), smoothstep(1.1, 7.0, m) * .85);
    }
    fragment float4 finish(Screen in [[stage_in]], texture2d<float> lit [[texture(0)]], texture2d<float> glow [[texture(1)]],
                           constant Finish &u [[buffer(0)]]) {
        float4 c = lit.sample(smooth, in.v, level(0));
        float3 rgb = pow(tone(c.rgb + glow.sample(smooth, in.v, level(0)).rgb * u.glow), 1 / 2.2);
        // Light on its own has no alpha, and premultiplied colour may not be brighter than its alpha.
        float alpha = max(saturate(c.a), max(rgb.r, max(rgb.g, rgb.b)));
        float2 at = in.v * u.size;
        rgb += (hash(at + fract(u.time) * 91) + hash(at + 17 + fract(u.time) * 53) - 1) * u.grain * alpha;
        return float4(clamp(rgb, 0.0, alpha), alpha);
    }
    """
}
