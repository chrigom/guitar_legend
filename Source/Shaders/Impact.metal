#include <metal_stdlib>
using namespace metal;

// Each contact reuses one RoadTile. Independent of frame rate, the same
// time and string always sample the same trajectories, including on pause.
struct Strike {
  float4 origin;     // fret anchor, local scale and perspective gradient
  float4 plane;      // pitch, upright, seed and star
  float4 emission;   // lane colour and gain
  float4 motion;     // opcode, elapsed ms, radius and slide direction
};

enum Light : ushort { ignition, reflection, glare, ember, jet, corona, column, chip, wake };
struct ImpactV {
  float4 position [[position]];
  float2 uv;
  half3 tint [[flat]];
  half2 shape [[flat]];
  half gain;
  ushort light [[flat]];
};

// Homogeneous x, y, w in the same camera as fretVertex. Both depth along
// the board and height above its strings change apparent size and parallax.
inline float3 projectStrike(Strike source, float3 p, float4 vp) {
  float k = source.origin.w * (p.y + p.z * (source.plane.x / source.plane.y));
  float2 xy = float2(p.x, p.y * source.plane.x - p.z * source.plane.y);
  return float3(source.origin.xy - k * float2(vp.x * 0.5, vp.w) + source.origin.z * xy, 1-k);
}

inline float4 clipStrike(float3 pos, float4 vp) {
  pos.y += vp.z * pos.z;
  return float4(pos.xy / vp.xy * float2(2,-2) + float2(-pos.z,pos.z), 0, pos.z);
}

inline float4 sequence(uint n) {
  n = (n ^ (n >> 16)) * 0x7feb352du;
  n = (n ^ (n >> 15)) * 0x846ca68bu;
  n ^= n >> 16;
  return float4(uint4(n, n >> 8, n >> 16, n >> 24) & 255u) * (1.0 / 255.0);
}

// Each strip rises out of the plane. Its thin hot edge peels away from the
// wider, slower afterglow. The last part detaches into a cooling filament.
inline float3 plume(thread ImpactV &v, Strike s, float4 vp, uint index,
                    float side, float u, float4 rnd) {
  float age = s.motion.y;
  float arrow = s.motion.w;
  float size = s.motion.z;
  float hand = (index & 1u) ? -1.0 : 1.0;
  float spread = index == 0 ? 0.08 : (index < 3 ? 0.39 : 0.94);
  float delay = index == 0 ? 0.0 : rnd.x * 15.0;
  float t = saturate((age - delay) / (152.0 + rnd.y * 44.0 - spread * 43.0));
  float release = smoothstep(0.31, 1.0, t);
  float reach = (1.0 - exp2(-6.3 * t)) * 0.90 + 0.10;
  float f = mix(release, 1.0, u);
  float a = f * reach;
  float phase = rnd.z * 6.28 + f * 5.8 - t * 7.4;
  float curve = sin(phase) * (15.0 + 11.0 * rnd.w);
  float width = mix(23.0, 10.0, spread) * (1.0 + 0.22 * cos(phase + 2.8));
  width *= (1.0 - u * 0.67) * (1.0 - t * 0.44);
  float top = 157.0 - 75.0 * spread + rnd.y * 20.0;
  float bend = hand * (10.0 + spread * 63.0) + arrow * 49.0;
  float3 p = float3(bend * a * (0.36 + 0.64*a) + curve * a + hand * spread * 11.0,
                    a * (rnd.z * 58.0 - 41.0) + hand * sin(a * 3.14) * 11.0,
                    a * top - 24.0 * a*a + 5.0);
  if (index == 0u) {
    p = float3((sin(phase) * 11.0 + arrow*51.0)*a, -53.0*a, 157.0*a);
    width = (29.0 - u * 18.0) * (1.0 - t * 0.4);
    bend = arrow * 51.0;
  }
  // The translucent sheet always presents its narrow, lit face to the eye.
  float2 axis = normalize(float2(top, bend));
  float3 pos = projectStrike(s, p * size, vp);
  pos.xy += side * width * size * s.origin.z * axis;
  float life = smoothstep(0.0, 0.12, t) * (1.0 - smoothstep(0.25, 1.0, t));
  v.light = index == 0u ? column : jet;
  v.uv = float2(side, u);
  v.gain *= half(life * (1.0 - spread * 0.29));
  v.shape = half2(half(rnd.z * 6.28 - t*7.4), half(hand));
  return pos;
}

inline float3 flight(float3 velocity, float t, float drag, float gravity) {
  return velocity * (1.0 - exp2(-drag * t)) - float3(0,0,gravity*t*t);
}

inline float3 spark(thread ImpactV &v, Strike s, float4 vp, uint index,
                    float2 corner, float4 rnd) {
  float4 r = sequence(index * 171u + uint(s.plane.z) + 71u);
  float delay = index < 8 ? rnd.w * 8.0 : 1.0 + rnd.w * 36.0;
  float duration = 108.0 + r.w * 112.0;
  float t = saturate((s.motion.y - delay) / duration);
  float size = s.motion.z;
  float side = (index & 1u) ? -1.0 : 1.0;
  bool front = index % 7u == 4u;
  bool trace = index < 8u || r.y > 0.85;
  float3 launch = float3(side * (10.0 + rnd.x * 78.0) + s.motion.w * 55.0,
                         front ? 62.0 + r.z * 58.0 : -60.0 + rnd.y * 108.0,
                         front ? 17.0 + rnd.z * 31.0 : 40.0 + rnd.z * 120.0);
  float drag = 2.5 + r.x * 3.1;
  float gravity = front ? 13.0 : 21.0 + r.y * 54.0;
  float3 root = float3(side * rnd.y * 11.0, rnd.z*14.0 - 7.0, 4.0);
  bool lateral = s.motion.x == 19;
  if (lateral) {
    float dir = s.motion.w;
    root = float3(-dir * rnd.z * 11.0, side * (12.0 + rnd.x * 17.0), 0);
    float dx = index % 5u == 0u ? 21.0 : -27.0 - rnd.x * 46.0;
    launch = float3(dir * dx, side * (11.0 + rnd.y * 49.0), rnd.z * 31.0);
    gravity = 14.0;
    size *= 0.68;
    v.gain *= 0.55h;
  }
  float3 head = root + flight(launch, t, drag, gravity);
  float energy = smoothstep(0.0,0.10,t) * (1.0 - smoothstep(0.34,1.0,t));
  if (index % 7u == 2u && !lateral) {
    // Hot flakes tumble on their own axes. As the face turns away the
    // bevel flashes and the visible silhouette shrinks to a thin sliver.
    float spin = t * (11.0 + rnd.y*9.0) + r.x*6.28;
    float azimuth = rnd.w * 6.28 + t * side * 4.1;
    float3 along = float3(cos(azimuth), sin(azimuth), 0);
    float3 across = float3(-along.y, along.x, 0) * cos(spin) + float3(0,0,sin(spin));
    float3 point = head + (along * corner.x * 7.8 + across * corner.y * 3.8) * (0.65+r.z*0.61);
    v.light = chip;
    v.gain *= half(energy * 0.85);
    v.shape = half2(half(abs(sin(spin))), half(side));
    if (s.plane.w > 0.5) v.tint = half3(1,0.7h,0.18h);
    return projectStrike(s, point*size, vp);
  }
  float3 tail = root + flight(launch, max(0.0,t - 0.048), drag, gravity);
  float3 p = projectStrike(s, head * size, vp);
  float3 q = projectStrike(s, tail * size, vp);
  float2 delta = p.xy - q.xy * (p.z/q.z);
  float speed = length(delta);
  float2 axis = speed > 0.001 ? delta / speed : float2(0,-1);
  // Keep the side sparks finer than the two bright edges of the pick.
  float width = (trace ? 4.4 : 2.80) * (lateral ? 0.72 : 0.61 + 0.93 * r.z) * size * s.origin.z;
  float trail = min(lateral ? 1.2 : 20.0, speed * (trace ? 0.51 + r.z * 1.72 : r.x*0.34));
  trail *= smoothstep(0.02,0.12,t);
  p.xy += axis * (corner.y * width + (corner.y - 1.0) * trail * 0.5);
  p.xy += float2(-axis.y, axis.x) * corner.x * width;
  v.light = ember;
  v.uv = corner;
  v.shape = half2(half(width / (width + trail * 0.5)), half(r.y));
  v.gain *= half(energy * (0.42 + r.x*0.54));
  if (s.plane.w > 0.5 && index % 3u != 0u) v.tint = half3(1,0.65h,0.08h);
  else if (index % 5u == 1u) v.tint = mix(v.tint, half3(1,0.63h,0.25h),0.73h);
  return p;
}

vertex ImpactV impactVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                            constant Strike *hits [[buffer(0)]],
                            constant float4 &vp [[buffer(1)]],
                            constant uint2 &group [[buffer(3)]]) {
  Strike s = hits[iid / group.x];
  uint index = iid % group.x;
  float4 rnd = sequence(uint(s.plane.z) + index * 941u);
  float2 corner = float2(vid & 1u, vid >> 1) * 2.0 - 1.0;
  ImpactV v;
  v.uv = corner;
  v.gain = half(s.emission.w);
  v.tint = half3(s.emission.rgb);
  v.shape = half2(0);
  float3 pos;
  if (s.motion.x == 19) {
    if (index == 0u) {
      // The wake follows the leading edge. There is no stationary radial
      // flash left on any of the strings crossed by a swipe.
      float2 xy = float2((corner.x * 46.0 - 24.0) * s.motion.w, corner.y * 56.0);
      pos = projectStrike(s, float3(xy * s.motion.z, 3), vp);
      v.light = wake;
      v.gain *= 0.67h;
      v.shape = half2(half(s.motion.y / 35.0), half(rnd.w));
    } else {
      pos = spark(v, s, vp, index-1u, corner, rnd);
    }
  } else if (group.y > 1u) {
    pos = plume(v, s, vp, index, corner.x, float(vid >> 1)/float(group.y), rnd);
  } else if (index >= 4u) {
    pos = spark(v, s, vp, index-4u, corner, rnd);
  } else {
    float t = saturate(s.motion.y / 180.0);
    float flash = (0.66 + 0.34 * smoothstep(0.0,0.071,t)) * (1.0-smoothstep(0.12,1.0,t));
    float size = s.motion.z;
    if (index == 1u) {
      v.light = reflection;
      float radius = 12.0 + 40.0 * t * (2-t);
      pos = projectStrike(s, float3(corner * 64.0, 0), vp);
      v.shape = half2(half(radius/64.0),half(t));
      v.gain *= half(flash);
    } else if (index == 3u) {
      v.light = corona;
      float rise = 0.16 + 0.84 * (1.0 - exp2(-6.0 * t));
      pos = projectStrike(s, float3(12.0*s.motion.w, 0, 58.0*rise)*size, vp);
      pos.xy += float2(60.0, 88.0*rise) * s.origin.z * corner * size;
      v.gain *= half(flash * smoothstep(0.0, 0.17, t));
      v.shape = half2(half(t), half(6.28*rnd.x));
    } else {
      v.light = index == 0u ? ignition : glare;
      pos = projectStrike(s, float3(0,0,7.0*size), vp);
      float2 span = index == 0u ? float2(55,56) : float2(78,8);
      pos.xy += span * s.origin.z * corner * size;
      v.gain *= half(flash * (index == 0u ? 1.0 : (1.0-smoothstep(0.0,0.72,t))));
      v.shape = half2(half(t), half(s.plane.w));
    }
  }
  // The envelope is constant across the whole instance. Collapse dormant
  // particles outside the clip volume instead of shading transparent pixels.
  v.position = v.gain > 0.0004h ? clipStrike(pos, vp) : float4(2,2,0,1);
  return v;
}

// Analytic bloom: integrate the narrow emission and successively wider
// lobes at each source, before UNorm clamping. No screen copy or blur over
// the score, camera, black glass or any unplayed note.
inline half falloff(half x, half k) { return exp2(-x*x*k); }

fragment half4 impactFragment(ImpactV v [[stage_in]]) {
  half2 p = half2(v.uv);
  half3 hue = v.tint;
  half3 hot = mix(hue, half3(1), 0.64h);
  half3 halo = hue*hue;
  half3 color;
  if (v.light == wake) {
    half x = p.x - 0.45h;
    half d = abs(p.y + 0.046h*sin(x*5.2h - v.shape.x));
    half radius = d + 0.38h*x - 0.12h*sin(7.0h*x + v.shape.x);
    half trail = smoothstep(-1.0h,-0.16h,p.x) * (1.0h - smoothstep(0.18h,0.76h,p.x));
    half edge = falloff(radius,82.0h) + 0.5h*falloff(radius-0.09h,62.0h);
    half glow = exp2(-x*x*3.4h - d*d*8.6h) * (1.0h - smoothstep(0.52h,1.0h,p.x));
    color = (halo*0.52h + hue*0.12h)*glow + hue*(edge*trail*0.53h);
  } else if (v.light == column) {
    half u = p.y;
    half bend = v.shape.x + u * 9.1h;
    half base = p.x + 0.14h*sin(bend);
    half whirl = sin(2.1h*bend + 6.4h*base);
    half noise = sin(4.7h*bend - 11.0h*base) * sin(bend - 14.0h*base);
    half q = base + 0.081h*whirl + 0.025h*noise;
    half d = abs(q);
    half core = falloff(q,34.0h + u*81.0h);
    half rim = falloff(d - (0.25h+0.12h*whirl), 190.0h);
    half flame = (0.82h + 0.18h*noise) * (1.0h - smoothstep(0.12h,1.0h,u));
    flame *= smoothstep(0.0h,0.16h,u);
    half body = falloff(q, 9.7h);
    color = (hot*(1.08h*core) + halo*(body + 0.52h*rim) + hue*(0.58h*rim)) * flame;
  } else if (v.light == chip) {
    half distance = abs(p.x)*0.81h + abs(p.y + p.x*0.13h);
    half aa = clamp(fwidth(distance)*0.55h,0.058h,0.32h);
    half diamond = 1.0h - smoothstep(0.33h-aa, 0.33h+aa, distance);
    half glint = saturate(0.5h + (p.y*0.83h + p.x*v.shape.y)*8.0h);
    half3 polished = mix(halo, hot, glint);
    color = polished * diamond * (1.01h + 1.23h * v.shape.x)
          + hue * exp2(-dot(p,p)*5.5h)*0.81h;
  } else if (v.light == jet) {
    half u = p.y;
    half phase = v.shape.x + u * 8.5h;
    half wave = sin(phase);
    half ripple = sin(phase * 2.13h + p.x*5.0h);
    half q = p.x + 0.22h*wave + 0.053h*ripple;
    half core = falloff(q,135.0h);
    half plume = falloff(q,11.0h);
    half ridge = falloff(q - v.shape.y * (0.27h + 0.20h*wave), 550.0h);
    half fade = (1.0h - smoothstep(0.62h, 1.0h, u)) * (1.0h - u*0.45h);
    fade *= smoothstep(0.01h, 0.24h, u) * (0.85h + 0.15h*ripple);
    color = (hot*(core*0.61h) + hue*(plume*0.51h + ridge*0.52h) + halo*falloff(p.x,5.6h)*0.47h) * fade;
  } else if (v.light == corona) {
    half2 center = p;
    half phase = v.shape.y + v.shape.x*9.0h;
    center.x += 0.09h * sin(phase + 4.8h*p.y);
    half n = sin(phase + p.x*15.0h + p.y*7.2h) * sin(phase*1.6h + p.y*21.0h - p.x*4.6h);
    half radius = dot(center,center);
    color = (halo*0.52h + hue*0.16h) * exp2(-radius*6.8h) * (0.94h + n*0.21h);
  } else if (v.light == ember) {
    half ratio = max(0.04h,v.shape.x);
    half along = (p.y - (1.0h - ratio)) / ratio;
    half d2 = p.x*p.x + along*along;
    half head = exp2(-d2*35.0h);
    half trail = smoothstep(-1.0h,0.58h,p.y) * falloff(max(0.0h,along),22.0h);
    half edge = falloff(p.x,95.0h) * trail;
    half glow = exp2(-d2*4.8h) + falloff(p.x,7.1h) * trail;
    color = hot*(head*1.84h + edge*1.02h) + hue*(0.51h*glow);
  } else if (v.light == ignition) {
    half rr = dot(p,p);
    half flare = exp2(-rr * (68.0h + v.shape.x * 98.0h));
    color = hot*(flare * 0.88h) + hue*(exp2(-rr * 17.0h) * 0.35h)
          + halo*(exp2(-rr * 5.8h)*0.48h);
  } else if (v.light == glare) {
    half center = falloff(p.x,5.2h);
    half streak = falloff(p.y,134.0h);
    color = (hot*streak*0.72h + hue*falloff(p.y,8.0h)*0.35h) * center;
  } else {
    half radius = length(p);
    half wave = radius - v.shape.x;
    half tilt = abs(p.y - p.x*(0.52h-v.shape.y));
    half shine = smoothstep(0.11h,0.58h,tilt) + 0.075h;
    half line = falloff(wave,3150.0h) + 0.54h*falloff(wave,147.0h);
    half mirror = falloff(p.x,75.0h) * falloff(p.y,7.4h);
    half specular = falloff(p.y+0.83h,760.0h) * falloff(p.x,7.1h);
    color = hue*(line*shine*0.83h + mirror*0.31h) + hot*(specular*0.55h);
  }
  // Every finite support ends at zero. In particular, a hot moving tip
  // cannot leave a vertical cut against the next, differently lit key.
  half edge = 1.0h - smoothstep(0.78h, 1.0h, max(abs(p.x),abs(p.y)));
  return half4(color * (v.gain * edge), 0);
}
