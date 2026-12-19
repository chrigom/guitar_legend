#include <metal_stdlib>
using namespace metal;
struct RoadTile {float4 origin,basis,uv,info;};
struct RoadV {
  float4 position [[position]];
  float2 local;
  float4 uv [[flat]];
  float4 flags [[flat]];
  float2 alpha [[flat]];
};

// The stage and its atmosphere share a single 64-byte record. Lighting
// follows the song clock even when the 3D camera refreshes less often.
inline RoadTile stageLight(RoadTile stage, uint index) {
  float time = stage.info.z, tint = stage.info.w;
  float y = stage.uv.x, height = stage.uv.y;
  if (index < 4) {
    float phase = float(index)*2.16;
    float x = 320.0*(0.1+float(index)*0.27);
    float shift = 166.4*sin(time*0.86+phase);
    float opacity = 0.6*(0.28+0.12*cos(time*3.0+phase));
    return RoadTile{float4(x-51.2,y,102.4,0),float4(shift,height*0.90,opacity,1),
                    float4(0),float4(4,max(tint,float(index%2)),0,0)};
  }
  uint i = index-4;
  float phase = float(i)*0.381+time*(0.04+0.008*float(i%5));
  float opacity = 0.6*(0.25+0.2*sin(float(i)+time*2.0));
  float x = 160.0+153.6*sin(float(i)*19.7+time*0.17);
  float size = float(i%4+1)*0.72;
  return RoadTile{float4(x,y+height*(1.0-fract(phase)),size,0),float4(0,size,opacity,1),
                  float4(0),float4(5,tint,0,0)};
}

vertex RoadV roadVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
           constant RoadTile* tiles [[buffer(0)]],constant float4& vp [[buffer(1)]]) {
  uint lights = tiles[0].info.x == 3 ? uint(tiles[0].info.y) : 0;
  RoadTile tile;
  if (iid > 0 && iid <= lights) tile = stageLight(tiles[0],iid-1);
  else tile = tiles[iid == 0 ? 0 : iid-lights];
  float2 t=float2(vid & 1,vid >> 1);
  if (tile.info.x==7 || tile.info.x==16) t.x+=(t.x-.5)*t.y*tile.info.y;
  float2 p=tile.origin.xy+tile.origin.zw*t.x+tile.basis.xy*t.y;
  float w=1;
  if (tile.info.x==11 || tile.info.x==13) {
    float k=(p.y-tile.info.y)*tile.info.z;
    w=1-k;
    p-=k*float2(vp.x*.5,vp.w);
  }
  p.y+=vp.z*w;
  RoadV v;
  v.position=float4((p/vp.xy)*float2(2,-2)+float2(-w,w),0,w);
  v.local=t;
  v.uv=tile.uv;
  v.flags=tile.info;
  v.alpha=tile.basis.zw;
  return v;
}

// Each patch has its own bounds in a packed, premultiplied texture. Average
// the pixel footprint only during minification. Atlas-wide mipmaps would
// pull neighbours into the tiny score glyphs and the thinnest sustain tails.
inline half4 filteredPatch(texture2d<half> sheet, float2 uv, float2 lo, float2 hi) {
  constexpr sampler linear(coord::pixel, filter::linear, address::clamp_to_edge);
  float2 dx = dfdx(uv), dy = dfdy(uv);
  if (max(dot(dx,dx),dot(dy,dy)) <= 1.21)
    return sheet.sample(linear,clamp(uv,lo,hi));
  float2 a = 0.375 * dx + 0.125 * dy;
  float2 b = 0.375 * dy - 0.125 * dx;
  return 0.25h * (sheet.sample(linear,clamp(uv+a,lo,hi)) +
                  sheet.sample(linear,clamp(uv-a,lo,hi)) +
                  sheet.sample(linear,clamp(uv+b,lo,hi)) +
                  sheet.sample(linear,clamp(uv-b,lo,hi)));
}

fragment half4 roadFragment(RoadV v [[stage_in]],texture2d<half> atlas [[texture(0)]],
                            texture2d<half> stage [[texture(1)]],
                            texture2d<half> fret [[texture(2)]],
                            texture2d<half> hud [[texture(3)]]) {
  constexpr sampler linearUV(coord::normalized,filter::linear,address::clamp_to_edge);
  float2 t=v.local;
  uint mode=uint(v.flags.x);
  if (mode==0 || mode==7 || mode==11 || mode==16) {
    // Interpolate the lateral distance first. Normalizing at the pixel
    // keeps the centerline straight across the two triangle halves.
    if (mode==7 || mode==16) t.x=.5+(t.x-.5)/(1.0+t.y*v.flags.y);
    float2 lo=min(v.uv.xy,v.uv.zw);
    float2 hi=max(v.uv.xy,v.uv.zw);
    float2 halfPixel=min((hi-lo)*.5,float2(.5));
    float2 xy=mix(v.uv.xy,v.uv.zw,t);
    lo+=halfPixel;
    hi-=halfPixel;
    half4 c=filteredPatch(atlas,xy,lo,hi);
    if (mode==16) {
      float2 shift=v.flags.zw;
      half4 next=filteredPatch(atlas,xy+shift,lo+shift,hi+shift);
      return mix(c,next,half(v.alpha.y))*half(v.alpha.x);
    }
    c*=half(v.alpha.x);
    c.a*=half(1.0-v.alpha.y);
    return c;
  }
  if (mode==8 || mode==13 || mode==14 || mode==15) {
    // Surface coordinates are rectified at the strike line in Swift.
    // Invert the live lane projection before sampling the cached material.
    bool projected = mode==8 && v.flags.y!=0;
    if (projected) {
      t.x=.5+(t.x-.5)/(1.0+v.flags.y*(v.flags.z+v.flags.w*t.y));
    }
    // A subpixel sliver is valid at the leading edge of a filling segment.
    float2 margin=min((v.uv.zw-v.uv.xy)*.5,float2(.5));
    float2 xy=mix(v.uv.xy,v.uv.zw,t);
    float2 lo=v.uv.xy+margin, hi=v.uv.zw-margin;
    half4 c;
    if (mode==14 || mode==15) {
      c = filteredPatch(hud,xy,lo,hi);
      if (mode==15) {
        // A 3-minute song advances by ~0.03 pixels per 120 Hz frame.
        // Include the fractional coverage of the edge in premultiplied RGBA.
        float2 delta=max(fwidth(t),float2(0.000001));
        float a=v.flags.y < 1 ? (v.flags.y-t.x)/delta.x : (t.y-v.flags.z)/delta.y;
        c *= half(saturate(0.5+a));
      } else {
        c.rgb *= half3(v.flags.yzw);
      }
    } else {
      c = filteredPatch(fret,xy,lo,hi);
      // The quad's derivatives must be evaluated before clipping a lane.
      if (projected && (t.x<0 || t.x>1)) return 0;
    }
    c *= half(v.alpha.x);
    c.a*=half(1.0-v.alpha.y);
    return c;
  }
  if (mode==3) {
    return half4(stage.sample(linearUV,t).rgb,1);
  }
  if (mode==6) {
    return half4(half3(v.flags.y*v.alpha.x),half(v.alpha.x));
  }
  if (mode==1) {
    float span=mix(v.flags.z,v.flags.w,t.y);
    float d=span-abs(t.x*320-160);
    float h=t.y*v.flags.y;
    // UV carries the two internal (position, opacity) stops from Swift.
    float4 stops = v.uv;
    float a = stops.y*saturate(h/stops.x)
            + (stops.w-stops.y)*saturate((h-stops.x)/(stops.z-stops.x))
            + (1-stops.w)*saturate((h-stops.z)/(1-stops.z));
    return half4(0,0,0,half(a*saturate(0.5+d/fwidth(d))));
  }
  float2 mid=t*2-1;
  half3 tint=v.flags.y==2 ? half3(.12,.85,1):v.flags.y==1 ? half3(1):half3(1,.62,.18);
  float extent=.125+.875*t.y;
  float opacity=mode==4 ? (1-smoothstep(.72,1.0,abs(mid.x)/extent))*(1-t.y) :
                          1-smoothstep(.5,1.0,dot(mid,mid));
  return half4(tint*half(v.alpha.x*opacity),0);
}

// Indexed, instanced solids share the highway's target and render pass.
// Use clip-space w rather than scaling a finished image. An elevated cap
// therefore has its own parallax and the contact ring stays on the board.
struct FretVertex { float4 point, surface; };
struct FretVarying {
  float4 position [[position]];
  // Thin bevels often cover just one sample. The pixel centre can be
  // outside their triangle, where extrapolating would brighten the seam.
  half4 color [[sample_perspective]];
};
vertex FretVarying fretVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                              constant RoadTile *tiles [[buffer(0)]],
                              constant float4& vp [[buffer(1)]],
                              const device FretVertex *vertices [[buffer(2)]]) {
  const RoadTile obj = tiles[iid];
  const FretVertex v = vertices[vid];
  float p = obj.basis.x, c = obj.basis.y;
  float2 axis = obj.info.zw;
  float2 planar = v.point.xy * obj.basis.zw;
  float side = planar.x*axis.y + planar.y*axis.x;
  float along = planar.y*axis.y - planar.x*axis.x;
  float k = obj.origin.w * (along + v.point.z * (p / c));
  float w = 1 - k;
  float2 local = float2(side, along * p - v.point.z * c);
  float2 pos = obj.origin.xy - k * float2(vp.x * 0.5, vp.w) + obj.origin.z * local;
  pos.y += vp.z * w;
  FretVarying out;
  out.position = float4(pos / vp.xy * float2(2,-2) + float2(-w,w), 0, w);
  float3 rgb = v.surface.rgb + v.surface.w * obj.uv.rgb;
  // A scored head catches the strike light across its curved shoulder.
  // Local coordinates keep the reflection attached to the solid while
  // the head advances in perspective, even on a full-width accent.
  if (obj.info.x == 17) {
    float t = 1.0 - obj.uv.w;
    float surface = 0.5 + (v.point.y - v.point.z * 0.45) * 0.016;
    float sheen = saturate(1.0 - abs(surface - (1.55 * t - 0.12)) * 3.2);
    float3 rim = obj.uv.rgb * (0.20 + 0.44 * t);
    rgb = saturate(rgb) + rim + float3(0.74, 0.83, 0.95) * (sheen * sheen);
  }
  float opacity = obj.uv.w * v.point.w;
  out.color = half4(float4(saturate(rgb) * opacity, obj.info.x == 12 ? 0.0 : opacity));
  return out;
}
fragment half4 fretFragment(FretVarying v [[stage_in]]) {
  return v.color;
}
