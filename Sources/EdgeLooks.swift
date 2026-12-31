/// The ways the light at the edges can look. The order is known to the shader.
enum EdgeLook: String, CaseIterable {
    case fire, waves, comet, lightning, sparks, equalizer, garland, hole

    var number: Int32 { Int32(EdgeLook.allCases.firstIndex(of: self)!) }

    var title: String {
        switch self {
        case .fire: String(localized: "Огонь")
        case .waves: String(localized: "Волны")
        case .comet: String(localized: "Комета")
        case .lightning: String(localized: "Молнии")
        case .sparks: String(localized: "Искры")
        case .equalizer: String(localized: "Эквалайзер")
        case .garland: String(localized: "Гирлянда")
        case .hole: String(localized: "Чёрная дыра")
        }
    }

    /// Everything but fire and waves, which live in EdgeFire.swift with the helpers used here.
    static let shader = """
    // The outline of the screen and the island, clockwise from the top left and moved inwards by `in`.
    // The short sides cut the corners the display rounds off.
    struct Way { float2 at[13]; };
    Way path(float2 screen, float2 bay, float in, float shift) {
        float w = screen.x - in, h = screen.y - in, l = (screen.x - bay.x) / 2 + shift - in, r = (screen.x + bay.x) / 2 + shift + in, b = max(bay.y, 0.0) + in, t = in + 10;
        return Way { { {in, in + 34}, {t, t}, {in + 34, in}, {l, in}, {l, b}, {r, b}, {r, in}, {w - 34, in}, {w - 10, t}, {w, in + 34}, {w, h}, {in, h}, {in, in + 34} } };
    }
    // How far a point is from the outline, how far along it, and the length of it all.
    float3 outline(float2 p, Way way) {
        float best = 1e6, along = 0, total = 0;
        for (int i = 0; i < 12; i++) {
            float2 side = way.at[i + 1] - way.at[i]; float size = length(side);
            if (size < 0.5) continue;
            float at = clamp(dot(p - way.at[i], side) / (size * size), 0.0, 1.0), d = distance(p, way.at[i] + side * at);
            if (d < best) { best = d; along = total + at * size; }
            total += size;
        }
        return float3(best, along, total);
    }
    float2 place(float along, Way way) {
        for (int i = 0; i < 12; i++) {
            float size = distance(way.at[i], way.at[i + 1]);
            if (along <= size) return mix(way.at[i], way.at[i + 1], along / max(size, 0.5));
            along -= size;
        }
        return way.at[12];
    }

    // Roughly the place at the edge below a point. It turns slowly in the corners, so nothing tears there.
    float2 root(float2 p, float d, constant Uniforms &u) {
        float k = max(28.0, u.reach * 1.8);
        return p - float2(away(p + float2(1, 0), u, k) - away(p - float2(1, 0), u, k), away(p + float2(0, 1), u, k) - away(p - float2(0, 1), u, k)) / 2 * d * 0.85;
    }

    // A single own color fades out on the far side; these looks need it everywhere.
    float3 tint(float2 p, constant Uniforms &u, constant float4 *colors) { return colors[1].a == 0 ? colors[0].rgb : around(p, u, colors).rgb; }
    float ending(float d, constant Uniforms &u) { return 1 - smoothstep(0.6, 1.0, d / u.reach); }
    float4 lit(float3 color, float a) { a = clamp(a, 0.0, 1.0); return float4(clamp(color, 0.0, 1.0) * a, a); }

    // The way along the screen's edges, without the island. Straight out to the edge along the sides, fanning out in the corners:
    // unlike the nearest place, it never tears.
    float3 rim(float2 p, constant Uniforms &u) {
        float2 inner = clamp(p, 160.0, u.screen - 160), v = p - inner;
        if (all(v == 0)) v = float2(0, -1); // under a tall island: its light goes with the top edge
        return outline(inner + v * 160 / max(abs(v.x), abs(v.y)), path(u.screen, 0, 0, 0));
    }

    // Two soft heads with long tails, chasing each other clockwise.
    float4 comet(float2 p, float d, constant Uniforms &u, constant float4 *colors) {
        float3 o = rim(p, u);
        float behind = fract((u.turn - o.y / o.z) * 2), ahead = (1 - behind) * o.z / 2;
        float power = max(pow(1 - behind, 2.5), exp(-ahead * ahead / 9000)), core = max(exp(-behind * o.z / 2 / 70), exp(-ahead * ahead / 3000));
        float depth = d / (u.reach * (0.16 + 0.5 * power));
        float a = (0.6 * exp(-depth * depth * 1.6) + 0.4 * exp(-depth * 2.5)) * (0.12 + 0.88 * power) * ending(d, u);
        return lit(mix(tint(p, u, colors), float3(1), 0.6 * core * exp(-depth * 1.5)), a);
    }

    // Arcs that crawl along the edge and break off. They move without flashing.
    float4 lightning(float2 p, float d, constant Uniforms &u, constant float4 *colors) {
        float a = 0.45 * exp(-d / 7), core = 0;
        float2 from = root(p, d, u); // bends depend on the place at the edge, not on the depth: otherwise the arcs would break into rings
        for (int i = 0; i < 3; i++) {
            float3 q = float3(from, 0) + i * 91.7;
            float bend = noise(float3(q.xy * 0.016, u.time * 1.3 + i * 9)) * 0.6 + noise(float3(q.xy * 0.05, u.time * 2.6)) * 0.27 + noise(float3(q.xy * 0.14, u.time * 4)) * 0.13;
            float off = abs(d - u.reach * max(bend * 1.25 - 0.28, 0.0)) * 0.8;
            float alive = smoothstep(0.42, 0.62, noise(float3(q.xy * 0.007, u.time * 0.8 + i * 5)));
            a += alive * (0.9 * exp(-off * off / 2.2) + 0.38 * exp(-off / 7)) * ending(d, u);
            core += alive * exp(-off * off / 1.6);
        }
        return lit(mix(tint(p, u, colors), float3(1), min(core * 0.8, 0.85)), a);
    }

    // Fireflies: glowing dust that rises past the edges, sways, and goes out away from them.
    float4 sparks(float2 p, float d, constant Uniforms &u, constant float4 *colors) {
        float a = 0.5 * exp(-d / (u.reach * 0.14)), core = 0;
        for (int i = 0; i < 4; i++) {
            float cell = 17 + 6 * i, x = p.x / cell + i * 0.37, column = floor(x);
            float y = p.y / cell + u.time * (0.35 + 0.6 * random(float3(column, i, 3)));
            float3 id = float3(column, floor(y), i * 7);
            if (random(id) < 0.45) continue;
            float2 spot = 0.3 + 0.4 * float2(random(id + 1.3), random(id + 5.7));
            spot.x += 0.1 * sin(u.time * 2 + random(id + 2) * 6.28);
            float r = length((float2(fract(x), fract(y)) - spot) * cell), life = pow(clamp(1 - d / u.reach, 0.0, 1.0), 0.8);
            life *= 0.65 + 0.35 * sin(u.time * (3 + 3 * random(id + 4)) + column);
            float size = 1.1 + 0.35 * i;
            a += life * (exp(-r * r / (size * size)) + 0.3 * exp(-r * r / (size * size * 7)));
            core += life * exp(-r * r / (size * size));
        }
        return lit(mix(tint(p, u, colors), float3(1), min(core * 0.6, 0.6)), a);
    }

    // Soft bars on every straight side, bass to treble and back. They get shorter towards the corners, so they never cross.
    float4 equalizer(float2 p, constant Uniforms &u, constant float4 *colors) {
        Way way = path(u.screen, u.bay, 0, u.shift);
        float a = 0, pitch = u.grain * 0.6, total = 0, wide = pitch * 0.3;
        for (int i = 0; i < 12; i++) {
            float2 side = way.at[i + 1] - way.at[i]; float size = length(side), start = total;
            total += size;
            if (size < 60) continue;
            side /= size;
            float at = dot(p - way.at[i], side), up = dot(p - way.at[i], float2(-side.y, side.x));
            if (at < 0 || at > size || up < 0) continue;
            float count = floor(size / pitch), x = at / size * count, bar = floor(x), middle = (bar + 0.5) / count * size, id = floor((start + middle) / pitch);
            float band = (0.5 - 0.5 * cos(id * 0.17)) * 2.999, level = mix(u.levels[int(band)], u.levels[int(band) + 1], fract(band));
            float height = u.reach * (0.15 + 0.05 * sin(id * 0.5 - u.time * 2) + 0.85 * level * (0.45 + 0.55 * noise(float3(id * 0.9, u.time * 3, 0))));
            height = min(height, 0.75 * min(middle, size - middle)) * smoothstep(60.0, 120.0, size);
            float off = length(float2((at - middle), max(up - height + wide, 0.0))) - wide; // round at the top
            float mine = smoothstep(1.0, -1.0, off) * mix(0.95, 0.6, up / max(height, 1.0)) + 0.25 * exp(-max(off, 0.0) / 4) * smoothstep(height + 12, height, up);
            a = max(a, mine * smoothstep(1.0, 5.0, height));
        }
        return lit(tint(p, u, colors), a);
    }

    // Lamps on a string. Each keeps its color and breathes in its own time; on a beat they all light up.
    float4 garland(float2 p, constant Uniforms &u, constant float4 *colors) {
        float size = u.grain * 0.17;
        Way way = path(u.screen, u.bay, size * 1.7, u.shift);
        float3 o = outline(p, way);
        float count = round(o.z / (u.grain * 2)), x = o.y / o.z * count, pitch = o.z / count;
        float3 light = 0; float a = 0, core = 0;
        for (int i = -2; i <= 2; i++) {
            int lamp = (int(x) + i + int(count)) % int(count);
            float r = distance(p, place((lamp + 0.5) * pitch, way));
            float on = min(0.3 + 0.7 * smoothstep(0.2, 0.8, 0.5 + 0.5 * sin(u.time * 1.4 + random(float3(lamp, 2, 9)) * 6.28)) + u.jump, 1.0);
            float3 color = colors[1].a == 0 ? colors[0].rgb : colors[lamp * (u.colors > 8 ? 5 : 1) % (u.colors - 1)].rgb;
            float bulb = smoothstep(size + 0.8, size - 0.8, r), halo = 0.55 * exp(-r * r / (pitch * pitch * 0.12)), mine = (bulb * (0.45 + 0.55 * on) + halo * on);
            light += color * mine; a += mine;
            core += on * exp(-r * r / (size * size * 0.4));
        }
        return lit(mix(light / max(a, 0.001), float3(1), min(core * 0.7, 0.7)), a);
    }

    // The island is the hole: light falls along the edges towards it, faster and brighter on the way, and circles it in a glowing disk.
    float4 hole(float2 p, float d, constant Uniforms &u, constant float4 *colors) {
        float3 o = rim(p, u);
        float turn = o.y / o.z * 6.2831853, middle = o.z / 2, way = abs(o.y - u.screen.x / 2 - u.shift - 18); // the island is that far along
        float far = min(way, o.z - way) / middle, near = 1 - far;
        // Free fall: the closer, the faster, and the longer the streaks are drawn out.
        float fall = 16 * pow(far + 0.02, 1.5) + u.time * 0.5;
        float flow = 0.65 * noise(float3(fall, d / u.reach * 2, 2 * cos(turn + 1))) + 0.35 * noise(float3(fall * 2.3, d / u.reach * 4, 9 + 3 * cos(turn + 2)));
        float depth = d / (u.reach * (0.2 + 0.3 * near * near));
        float a = exp(-depth * depth * 1.4) * (0.1 + 0.75 * near * near) * (0.3 + 1.4 * smoothstep(0.25, 0.8, flow)), hot = 0;
        if (u.bay.x > 0) {
            float2 c = p - float2(u.screen.x / 2 + u.shift, 0), q = abs(c) - float2(u.bay.x / 2, u.bay.y) + u.corner;
            float r = max(length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - u.corner, 0.0);
            float angle = atan2(c.y / (u.bay.y + 30) + 0.01, c.x / (u.bay.x / 2 + 30)); // 0 on the right, pi on the left
            float arms = 0.7 * noise(float3(angle * 1.8 + r * 0.02 - u.time * 0.9, r * 0.028 + u.time * 0.35, 3)) + 0.3 * noise(float3(angle * 3.6 + r * 0.03 - u.time * 1.8, r * 0.05 + u.time * 0.6, 8));
            float bright = 1 + 0.4 * cos(angle) + 0.5 * u.jump; // the side that turns towards us is brighter
            float disk = exp(-r / (u.reach * 0.3)) * (0.25 + 1.5 * smoothstep(0.2, 0.85, arms)) * bright;
            float ring = exp(-r / 5) * (0.7 + 0.3 * bright);
            // The disk seen from its side: a blade of light along the top edge.
            float side = max(abs(c.x) - u.bay.x / 2, 0.0), thin = 5 + u.reach * 0.16 * exp(-side / 90);
            float blade = exp(-c.y * c.y / (thin * thin)) * exp(-side / (u.reach * 1.8)) * bright * step(0.5, side);
            a += disk + 0.9 * ring + 0.9 * blade;
            hot = 0.6 * ring + 0.3 * blade + 0.12 * disk;
        }
        a = (1 - exp(-a * 1.3)) * ending(d, u);
        a += (random(float3(p, 1)) - 0.5) / 255 * step(0.004, a); // hides the steps of so long a gradient
        return lit(mix(tint(p, u, colors), float3(1), min(hot, 0.65)), a);
    }

    float4 other(float2 p, constant Uniforms &u, constant float4 *colors) {
        float d = max(away(p, u, 28), 0.0);
        if (d > u.reach) return 0;
        switch (u.look) {
            case 2: return comet(p, d, u, colors);
            case 3: return lightning(p, d, u, colors);
            case 4: return sparks(p, d, u, colors);
            case 5: return equalizer(p, u, colors);
            case 7: return hole(p, d, u, colors);
            default: return garland(p, u, colors);
        }
    }
    """
}
