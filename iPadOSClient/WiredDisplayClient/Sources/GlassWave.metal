// The glass wave (P1-188): the front where the Light Mode warp cover opens over the Mac's
// desktop, or closes over it when leaving. Applied to the cover only, never to the video view.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// The glass ring's refraction (P1-191), shared by the cover below, the demo desktop and the
/// video renderer (`MetalVideoRenderer`, same formula): how far, along the ring's radius, a point
/// samples from. `d`: distance from the front (> 0 still covered); `ring`: the ring's thickness,
/// behind the front; `amp`: strength, in the same units. A convex ring magnifies what is under
/// it and pushes it outward, the way a thick lens of glass rolling across the screen would.
inline float lensShift(float d, float ring, float amp) {
    float x = (d + ring * 0.5) / (ring * 0.5);   // -1 at the ring's inner edge, +1 at the front
    return amp * (x + 0.6) * exp(-x * x);
}

/// A cheap hash for the sling-ring sparks (P1-236): 0…1 per integer cell.
inline float sparkHash(float x) { return fract(sin(x * 12.9898 + 78.233) * 43758.5453); }

/// AirDrop-style ring (P1-201, prototype): a weaker echo trails the front and pushes the other
/// way, so the ring reads as a shock wave rather than a lens. `echo` 0 = the plain ring.
inline float lensShiftEcho(float d, float ring, float amp, float echo) {
    float s = lensShift(d, ring, amp);
    if (echo > 0.0) { s -= echo * 0.4 * lensShift(d + ring * 1.7, ring * 0.6, amp); }
    return s;
}

/// The window's rim while it is pressed against the screen's edges (P1-192): like the edge of a
/// glass slab, it magnifies toward each side. `bevel` wide, `amp` strong, in points; same
/// formula as `MetalVideoRenderer`.
inline float2 bevelShift(float2 p, float2 size, float bevel, float amp) {
    float2 a = p / bevel, b = (size - p) / bevel;
    return amp * float2(exp(-a.x * a.x) - exp(-b.x * b.x), exp(-a.y * a.y) - exp(-b.y * b.y));
}

/// How much farther red bends than green, and blue less (P1-193): the refraction's
/// chromatic aberration, at most `kDispersionMax` points apart from green. Same values in
/// `MetalVideoRenderer`.
constant float kDispersion = 0.3;
constant float kDispersionMax = 6.0;
constant float kDomeReach = 260.0;

/// For `.layerEffect` on the simulator's demo desktop: the same refraction, with the same
/// colour split, as the video.
[[ stitchable ]] half4 lensRefract(float2 pos, SwiftUI::Layer layer, float2 center, float radius,
                                   float ring, float amp, float2 size, float bevel, float bevelAmp,
                                   float disp, half4 fringe, float tinted, float style,
                                   float bulge, float bulgeRadius) {
    float2 rel = pos - center;
    float r = max(length(rel), 1.0);
    // P1-223: the convex desktop, as in `MetalVideoRenderer`; it adds no colour split.
    float2 dome = float2(0.0);
    if (bulge > 0.0) {
        float rn2 = min(dot(rel, rel) / (bulgeRadius * bulgeRadius), 1.0);
        dome = -rel * (bulge * (1.0 - rn2));
    } else if (bulge < 0.0) {
        // Leaving (P1-224): the Liquify-style pucker, as in `MetalVideoRenderer`.
        float r0 = max(length(rel), 1e-3);
        float2 dir = rel / r0, lo = center, hi = size - center;
        // P1-225: an elliptical reach, soft-limited by `bulgeRadius` (no crease to the corners).
        float2 k = dir / max(float2(dir.x > 0.0 ? hi.x : lo.x, dir.y > 0.0 ? hi.y : lo.y), float2(1.0));
        float inv = length(k), invB = 1.0 / max(bulgeRadius, 1.0);
        float rn = r0 * sqrt(sqrt(inv * inv * inv * inv + invB * invB * invB * invB));
        if (rn < 1.0) { dome = rel * (pow(max(rn, 1e-4), 1.0 / (1.0 - bulge) - 1.0) - 1.0); }
    }
    // SwiftUI's layer goes blank when asked for a very large sample reach: the dome is held to
    // `kDomeReach` (the Swift side's `Motion.domeReach`) and kept on the picture.
    float dl = length(dome);
    if (dl > kDomeReach) { dome *= kDomeReach / dl; }
    dome = clamp(pos + dome, float2(0.5), size - 0.5) - pos;
    float2 shift = -rel / r * lensShiftEcho(r - radius, ring, amp, style);
    if (bevelAmp > 0.0) { shift += bevelShift(pos, size, bevel, bevelAmp); }
    half4 g = layer.sample(pos + dome + shift);
    if (length(shift) < 0.05) { return g; }
    pos += dome;
    float2 split = shift * min(kDispersion * disp, kDispersionMax * disp / length(shift));
    half4 rr = layer.sample(pos + shift + split);
    half4 bb = layer.sample(pos + shift - split);
    // Leaving (P1-200): the split's sides in the ready-to-connect screen's colour.
    if (tinted > 0.5) { return half4(rr.rgb * fringe.rgb + bb.rgb * (1.0h - fringe.rgb), g.a); }
    return half4(rr.r, g.g, bb.b, g.a);
}

/// - center: where the wave starts (the hero icon), in the layer's points.
/// - radius: the front's distance from `center`. Inside it the cover thins to clear.
/// - feather: how quickly the cover reaches full strength ahead of the front.
/// - haze: how far behind the front the cover thins out (P1-190).
/// - ring, amp: the glass ring under the front and its refraction (P1-191).
/// - lead: how far ahead of the front the ring's light reaches.
/// - split: the colour fringe the ring's refraction makes, in points.
/// - time: seconds since the wave started; it moves the light's lobes.
/// - glow: the ring's light, 0…1. flash: the burst at the icon that launches the ring, 0…1.
/// - boost: 1 in Light Mode; above 1 in Dark Mode (P1-195), where the edge, its colour fringe
///   and the split are stronger so they read against the dark desktop.
[[ stitchable ]] half4 glassWave(float2 pos, SwiftUI::Layer layer,
                                 float2 center, float radius, float feather, float haze,
                                 float ring, float amp, float lead, float split,
                                 float time, float glow, float flash, half4 tintA, half4 tintB,
                                 float boost, float tinted, float style,
                                 float spin, float spinDir, float inner) {
    float2 rel = pos - center;
    float r = max(length(rel), 1.0);
    float2 dir = rel / r;
    float d = r - radius;   // > 0: still under the cover

    // The warp under the ring bends exactly like the desktop does: one piece of glass.
    float shift = lensShiftEcho(d, ring, amp, style);
    float2 s = pos - dir * shift;
    // AirDrop style (P1-201): as the ring launches, the field is drawn in toward the icon for
    // a moment, then let go.
    if (style > 0.5 && flash > 0.0 && time < 0.16) {
        float k = sin(time / 0.16 * 3.14159265);
        s = center + (s - center) * (1.0 + 0.06 * k * exp(-r / 500.0));
    }
    half4 mid = layer.sample(s);
    half4 base = mid;
    if (split > 0.0 && amp > 0.0) {
        float2 ab = dir * split * saturate(abs(shift) / amp);
        half4 rr = layer.sample(s + ab);
        half4 bb = layer.sample(s - ab);
        base = half4(rr.r, mid.g, bb.b, mid.a);
    }

    // Ahead of the front the cover is whole. At the front it is frosted glass (the refracted
    // desktop shows through), and behind it the frost thins out like mist (P1-190).
    float frost = 0.26;
    float cover;
    if (d > 0.0) {
        cover = mix(frost, 1.0, smoothstep(0.0, feather, d));
    } else {
        float m = smoothstep(-haze, 0.0, d);
        cover = frost * m * m;
    }
    base *= half(cover);

    // The ring's light lives in the glass: a faint tint through its body, a soft glow just
    // ahead of it, and one bright edge at the front (owner: the ring must not look thick).
    float angle = atan2(rel.y, rel.x);
    // P1-235 (owner: "light ringnya dibuat animasi berputar"): the light turns round the ring by
    // `spin` radians, its lobes, hot spots and key with it; `spinDir` is the way it turns.
    float turned = angle - spin;
    float lobes = 0.5 + 0.5 * sin(2.0 * turned + time * 1.4) * cos(turned - time * 0.7 + 1.2);
    half3 tint = mix(tintA.rgb, tintB.rgb, half(lobes));
    float x = (d + ring * 0.5) / (ring * 0.5);
    float body = exp(-x * x) * 0.10;
    float ahead = 0.0;
    if (d > 0.0) {
        float k = saturate(1.0 - d / lead);
        ahead = k * k * k * (k * (k * 6.0 - 15.0) + 10.0) * 0.25;   // P1-204: was 0.55
    }
    half g = half(saturate((body + ahead) * glow));
    half3 rgb = base.rgb * (1.0h - g) + tint * g;
    half a = base.a * (1.0h - g) + g;
    // The ring's light (P1-202, owner: light, not three solid lines). One band of light: a
    // thin core with a soft bloom around it, never the same strength all the way round. It is
    // brightest where the edge faces a light from the upper left, has a weaker reflection
    // opposite, and two hot spots drift around it. The colour split is a wide, faint prismatic
    // haze that overlaps the core, red outward and blue inward, only where the light is.
    // Squares written out: Metal's pow is undefined (NaN) for a negative base.
    float la = atan2(-0.8, -0.6) + spin;
    float facing = dot(dir, float2(cos(la), sin(la)));
    // A comet: a bright head where the light faces, and a tail fading behind it the way it
    // came (P1-235), over the old broad key.
    float da = angle - la;
    da -= 6.2831853 * rint(da / 6.2831853);
    float hd = da / 0.45;
    float behind = -da * spinDir;
    float tail = behind > 0.0 ? exp(-behind / 1.1) * 0.75 : 0.0;
    float key = max(saturate(facing) * saturate(facing) * 0.6, max(exp(-hd * hd), tail));
    float back = saturate(-facing) * saturate(-facing) * 0.35;
    float drift = 0.5 + 0.5 * sin(2.0 * turned + time * 2.2);
    drift = drift * drift * drift;
    // P1-235: while the light turns, the rest of the ring is dimmer (floor 0.06, was 0.18) so the
    // head reads as one light travelling round it, not a ring lit all over.
    float floorL = mix(0.18, 0.06, abs(spinDir));
    float env = floorL + (1.0 - floorL) * saturate(max(max(key, back), drift * 0.8) * (0.7 + 0.3 * lobes));
    float lit = saturate(glow * 1.8) * env;
    float c = (d + 0.5) / (1.4 * boost);
    float core = exp(-c * c);
    float b1 = d / (12.0 * boost), b2 = d / (34.0 * boost);
    float bloom = exp(-b1 * b1) * 0.32 + exp(-b2 * b2) * 0.10;
    // AirDrop style (P1-201): the echo is a soft ripple of the same light.
    if (style > 0.5) {
        float e = (d + ring * 1.7) / 9.0;
        bloom += exp(-e * e) * 0.16;
    }
    float lip = core * 0.85 * lit * min(boost, 1.3);
    half3 bloomC = mix(half3(1.0h), tint, 0.5h);
    rgb += bloomC * half(bloom * lit * boost);
    a = max(a, half(saturate(bloom * lit * boost)));
    // Outer glow (P1-204, owner: light outside the ring, as AirDrop): light spilling ahead of
    // the front, added on top so it brightens what it falls on, strongest at the front and
    // fading over ~200 pt, a little stronger where the ring is lit.
    if (d > -2.0) {
        float o = max(d, 0.0);
        float g1 = o / (26.0 * boost), g2 = o / (90.0 * boost);
        float spill = (exp(-g1 * g1) * 0.38 + exp(-g2 * g2) * 0.22)
                    * saturate(glow * 1.8) * mix(0.55 + 0.45 * env, 0.25 + 0.75 * env, abs(spinDir));
        // P1-239: leaving, the spill is the portal's colour (70 % tint, was 30 %), so over a
        // white page it reads as amber light, not a white wash.
        half3 spillC = mix(half3(1.0h, 0.98h, 0.94h), tint, spinDir < 0.0 ? 0.7h : 0.3h);
        rgb += spillC * half(spill);
        a = max(a, half(saturate(spill)));
    }
    // P1-240 (owner: "di dalam lingkaran ada glow warna hijau hingga lingkaran setengah layar"):
    // arriving, the inside of the ring is lit with the Connected green, strongest just inside
    // the rim and fading toward the icon. Light with some cover (85 % of its strength), so it
    // reads green over any desktop colour, not just brighter (on purple, added teal alone turned
    // blue); `inner` fades it out as the dome flattens.
    if (inner > 0.0 && d < 0.0) {
        float t = saturate(-d / max(radius, 1.0));
        float w = 1.0 - t;
        w *= 0.85 + 0.15 * lobes;
        // The Connected status green (system green, as `Brand.laneInput`), a fifth of the
        // ring's teal in it so the two belong together.
        half3 innerTint = mix(half3(0.19h, 0.82h, 0.35h), tintA.rgb, 0.2h);
        float k = w * 0.55 * inner;
        rgb += innerTint * half(k);
        a = max(a, half(saturate(k * 0.85)));
    }
    // Sling-ring sparks (P1-236, owner: "putarannya seperti ring light portalnya dr strange"):
    // while the light turns, short bright arcs race round the rim at three speeds, and sparks
    // are flung off it, trailing back against the turn and flying outward as they fade.
    // P1-238: only near the rim and in the band the sparks fly through; elsewhere (most of the
    // screen) this is skipped, for the frame rate.
    if (spinDir != 0.0 && glow > 0.0 && d > -24.0 * boost && d < 150.0 * boost) {
        float sparkle = 0.0;
        float w = 0.35 + 0.65 * env;
        float rimBand = (d + 1.0) / (7.0 * boost);
        float onRim = exp(-rimBand * rimBand);
        for (int i = 0; i < 3; i++) {
            float n = 40.0 + 26.0 * float(i);
            float fa = (angle - spinDir * time * (8.0 + 4.0 * float(i))) / 6.2831853 * n;
            float cell = fmod(floor(fa) + n * 8.0, n);
            float h = sparkHash(cell + 31.0 * float(i));
            float f = fract(fa);
            float head = spinDir > 0.0 ? f : 1.0 - f;
            sparkle += onRim * (h > 0.45 ? head * head * head * head * (0.9 - 0.2 * float(i)) : 0.0);
        }
        // P1-237: arriving (spinDir > 0) keeps only a light shimmer on the rim, 40 %, and no
        // flung sparks, so the glass and its refraction lead; leaving keeps the full portal.
        bool closing = spinDir < 0.0;
        if (!closing) sparkle *= 0.4;
        float flung = 150.0 * boost;
        if (closing && d > 0.0 && d < flung) {
            float o = d / flung;
            float n = 72.0;
            float fa = (angle + spinDir * (o * 0.9 - time * 6.0)) / 6.2831853 * n;
            float cell = fmod(floor(fa) + n * 8.0, n);
            float h = sparkHash(cell + 7.0);
            if (h > 0.6) {
                float across = (fract(fa) - 0.5) / 0.14;
                float along = fract(o * 2.2 - time * 3.5 + h * 5.0);
                float dash = exp(-across * across) * smoothstep(0.0, 0.25, along) * (1.0 - smoothstep(0.35, 0.6, along));
                sparkle += dash * (1.0 - o) * (1.0 - o) * 1.3;
            }
        }
        sparkle = saturate(sparkle * w * saturate(glow * 1.8));
        half3 sparkC = mix(half3(1.0h, 0.97h, 0.9h), tint, closing ? 0.75h : 0.35h);   // P1-239: amber sparks on white
        rgb += sparkC * half(sparkle);
        a = max(a, half(sparkle));
    }
    // Prismatic haze (P1-193, P1-198 tinted when leaving).
    float fr = (d - 3.0 * boost) / (5.0 * boost), fb = (d + 3.0 * boost) / (5.0 * boost);
    float fringe = lit * min(0.30 * boost, 0.5);
    half3 outerC = mix(half3(1.0h, 0.30h, 0.40h), tintA.rgb, half(tinted));
    half3 innerC = mix(half3(0.30h, 0.50h, 1.0h), tintB.rgb, half(tinted));
    rgb += outerC * half(exp(-fr * fr) * fringe) + innerC * half(exp(-fb * fb) * fringe);
    a = max(a, half(max(exp(-fr * fr), exp(-fb * fb)) * fringe));
    // The burst that launches the ring: white light at the icon, opening and gone in 0.3 s.
    // P1-239: 0.2 s (was 0.3), opening faster, so it is gone before the desktop shows in the
    // ring (it washed the first view of it white).
    if (flash > 0.0 && time < 0.2) {
        float fr = r / (24.0 + 1050.0 * time);
        float fade = 1.0 - time / 0.2;
        lip += exp(-fr * fr) * fade * fade * flash;
    }
    half l = half(saturate(lip));
    return half4(rgb * (1.0h - l) + half3(1.0h) * l, a * (1.0h - l) + l);
}

/// The screen's edge catching the light (P1-189). Drawn on a full-screen layer above the
/// desktop: a soft glow and a thin bright line along the edge, lit only where a wave from
/// `center` with front `radius` crosses it.
/// - size: the layer's size, in points; corner: the screen's corner radius.
/// - reach: how far, across the wave, the lit stretch extends.
/// - alpha: overall strength; light: 1 in Light Mode (softer, no white core).
[[ stitchable ]] half4 rimGlow(float2 pos, half4 colour, float2 size, float corner,
                               float2 center, float radius, float reach, float time,
                               float alpha, float light, half4 tintA, half4 tintB) {
    // Distance inside the rounded screen edge.
    float2 half_ = size * 0.5;
    float2 q = abs(pos - half_) - (half_ - corner);
    float outside = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;
    float inset = max(-outside, 0.0);

    // Lit where the wave crosses: full at the front, fading ahead and behind it.
    float2 rel = pos - center;
    float d = length(rel) - radius;
    float dx = d / (d > 0.0 ? reach * 0.35 : reach);
    float lit = exp(-dx * dx);

    float angle = atan2(rel.y, rel.x);
    float lobes = 0.5 + 0.5 * sin(2.0 * angle + time * 1.4) * cos(angle - time * 0.7 + 1.2);
    half3 tint = mix(tintA.rgb, tintB.rgb, half(lobes));

    float core = inset / 4.0, thin = inset / 1.6;
    float glow = exp(-inset / 24.0) * 1.1 + exp(-core * core) * 0.8;
    // P1-203: a soft line that swells and fades along the edge, so it reads as light.
    float line = exp(-thin * thin) * (1.0 - light * 0.3) * (0.35 + 0.65 * lobes);
    float a = saturate(glow * lit * alpha * (0.7 + 0.3 * lobes));
    float w = saturate(line * lit * alpha);
    half3 rgb = tint * half(a) * (1.0h - half(w)) + half3(1.0h) * half(w);
    return half4(rgb, half(saturate(a + w - a * w)));
}

/// The window's edge highlight while it lands (P1-193): a thin specular line along the rounded
/// edge, brightest where it faces a light from the upper left, a soft sheen inside it, and a
/// red/blue fringe just inside the line (the edge's chromatic aberration).
/// - boost: 1 in Light Mode; above 1 in Dark Mode (P1-195): a brighter line, and a wider,
///   stronger fringe.
[[ stitchable ]] half4 edgeHighlight(float2 pos, half4 colour, float2 size, float corner,
                                     float energy, half4 tint, float boost, half4 tint2, float tinted) {
    float2 half_ = size * 0.5;
    float2 p = pos - half_;
    float2 q = abs(p) - (half_ - corner);
    float outside = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;
    float inset = max(-outside, 0.0);
    // Outward normal of the rounded rectangle.
    float2 n = (q.x > 0.0 && q.y > 0.0) ? normalize(q) * sign(p)
             : (q.x > q.y ? float2(sign(p.x), 0.0) : float2(0.0, sign(p.y)));
    // As light, not lines (P1-203, the ring's P1-202 treatment): a thin core with a soft bloom
    // inside the edge, brightest where it faces a light from the upper left, a weaker
    // reflection opposite, dim elsewhere; the colour split a faint, wide prismatic haze.
    float facing = dot(n, normalize(float2(-0.6, -0.8)));
    float key = saturate(facing) * saturate(facing);
    float back = saturate(-facing) * saturate(-facing) * 0.4;
    float env = 0.22 + 0.78 * saturate(max(key, back));
    float c = inset / (1.4 * boost);
    float line = saturate(exp(-c * c) * env * boost * 0.9);
    float b1 = inset / (10.0 * boost);
    float sheen = (exp(-b1 * b1) * 0.30 + exp(-inset / (30.0 * boost)) * 0.10) * env * boost;
    float fr = (inset - 2.0 * boost) / (5.0 * boost), fb = (inset - 7.0 * boost) / (5.0 * boost);
    float red = exp(-fr * fr) * min(0.28 * boost, 0.45) * env;
    float blue = exp(-fb * fb) * min(0.28 * boost, 0.45) * env;
    half3 rgb = half3(1.0h) * half(line) + mix(half3(1.0h), tint.rgb, 0.5h) * half(sheen)
              + mix(half3(1.0h, 0.3h, 0.4h), tint2.rgb, half(tinted)) * half(red)
              + mix(half3(0.3h, 0.5h, 1.0h), tint.rgb, half(tinted)) * half(blue);
    float a = saturate(max(max(line, sheen), max(red, blue)));
    return half4(rgb * half(energy), half(a * energy));
}
