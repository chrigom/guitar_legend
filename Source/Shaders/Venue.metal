#include <metal_stdlib>
using namespace metal;
struct VenueVertex {
    packed_float3 position;
    packed_uchar4 color;
    packed_short2 uv;
    packed_short2 light;
};
struct VenuePixel {
    float4 clip [[position]];
    float4 color;
    float2 uv;
    float2 light;
};
vertex VenuePixel rigging(uint id [[vertex_id]],device const VenueVertex *vertices [[buffer(0)]],
    constant float4 *camera [[buffer(1)]]) {
    VenueVertex v=vertices[id];
    float3 delta=float3(v.position)-camera[0].xyz;
    float z=dot(delta,camera[3].xyz)+camera[0].w;
    float x=dot(delta,camera[1].xyz)*camera[1].w;
    float y=dot(delta,camera[2].xyz)*camera[2].w;
    VenuePixel o;
    o.clip=float4(x,y+camera[5].w*z,z-0.1,z);
    o.color=float4(uchar4(v.color))/255.0;
    o.uv=float2(short2(v.uv))/16384.0;
    o.light=float2(short2(v.light))/16384.0;
    return o;
}
// Optics are evaluated in the local frame of each lamp. The envelope
// reaches zero *before* a cell or a triangle ends. No seams at the mesh
// boundary and no fixed-resolution light cookies when the camera moves in.
inline float4 emitter(uint fx, float2 uv) {
    // Lobby fixtures share a light cone and a lens with a different
    // optical centre. These fans already have independent unit UVs.
    if (fx == 8 || fx == 9) {
        float2 p = uv - (fx == 8 ? float2(0.5) : float2(0.30, 0.70));
        float r2 = dot(p,p);
        float glow = (fx == 8) ? 0.91 * exp2(-22.0*r2) : 0.81 * exp2(-54.0*r2);
        float ray = min(abs(p.x+0.36*p.y), abs(p.y-0.36*p.x));
        glow += 0.32*exp2(-92.0*ray-12.0*r2);
        if (fx == 9) {
            float2 q = float2(p.x-p.y,p.x+p.y)*0.707107;
            float spread = abs(q.y) / (0.075 + 0.43*max(q.x,0.0));
            glow += (1.0-smoothstep(0.03,1.0,spread))*smoothstep(-0.02,0.12,q.x)
                *(1.0-smoothstep(0.12,0.81,q.x))*0.66;
        }
        float2 margin = min(uv,1.0-uv);
        return float4(1,1,1, saturate(glow)*smoothstep(0.0,0.13,min(margin.x,margin.y)));
    }
    if (fx == 2 || fx == 3 || fx == 7) {
        float2 p = 2.0 * fract(uv * 4.0) - 1.0;
        float r2 = dot(p,p);
        float edge = 1.0 - smoothstep(0.52,0.985,r2);
        if (fx == 7) {
            float d = sqrt(r2) - 0.66;
            return float4(1,1,1,edge * (0.65 * exp2(-65*d*d) + 0.18 * exp2(-8*d*d)));
        }
        if (fx == 3) {
            float lens = 0.55 * exp2(-18.0*r2) + 0.12*exp2(-4.0*r2);
            return float4(1,1,1,lens * edge);
        }
        float2 diagonal = abs(float2(p.x+p.y,p.x-p.y)) * 0.707107;
        float ray = min(diagonal.x,diagonal.y);
        float crossRay = min(abs(p.x),abs(p.y));
        float peak = 0.53 * exp2(-47.0*r2) + 0.38 * exp2(-6.3*r2);
        float spikes = 0.26*exp2(-22.0*ray-2.8*r2) + 0.14*exp2(-28.0*crossRay-4.1*r2);
        return float4(1,1,1,edge * (1.0-exp2(-1.65*(peak+spikes))));
    }
    if (fx == 6) return float4(1,1,1,smoothstep(0.0,1.0,uv.y));
    // Tapered cones and broad panels. A perspective-correct transverse
    // coordinate contracts to the tip, preserving a soft edge at any depth.
    float h = saturate(uv.y);
    float d = fx == 4 ? abs(uv.x) / max(0.0001,1.0-h) : abs(2.0*uv.x-1.0);
    float along = smoothstep(0.0,0.24,h) * (1.0-smoothstep(0.78,1.0,h));
    float lobe = (1.0 - smoothstep(0.08,1.0,d)) * (0.21 + 0.76*h);
    return float4(1,1,1,lobe * along);
}
// Integrated coverage of a strip, including strokes smaller than a pixel.
inline float band(float x, float center, float radius, float pixel) {
    float d = x-center;
    return saturate(0.5+(d+radius)/pixel)-saturate(0.5+(d-radius)/pixel);
}

// The LED wall, cabinets and platform are seen in extreme close-up.
// Evaluate their profiles on the actual mesh instead of enlarging a bitmap.
inline float4 synthSurface(uint fx, float2 uv, float time) {
    if (fx == 10) {
        float y = uv.y-0.5;
        float phase = uv.x * 6.2831853;
        float wave = 0.041*sin(2.0*phase+time*0.91)+0.018*cos(5.0*phase-time*0.54);
        float dist = y-wave;
        float fade = smoothstep(0.0,0.50,abs(y));
        float3 rgb = mix(float3(0.83,0.085,0.64), float3(0.055,0.58,1), fade);
        float glow = exp2(-96.0*dist*dist);
        float ridge = exp2(-2600.0*dist*dist);
        float echo = y+0.026*sin(phase*3.0+time*.63)+.04;
        rgb += float3(0.14,0.12,0.14)*glow + float3(0.10,0.22,0.18)*ridge;
        rgb += float3(0.04,0.13,0.09)*exp2(-7500.0*echo*echo);
        return float4(rgb,1);
    }
    if (fx == 11) {
        // A mirrored four-band equalizer mask in front of the luminous wall.
        float x = 4.0*uv.x;
        float index = clamp(floor(x),0.0,3.0);
        float top = float4(.615,.443,.553,.488)[uint(index)] + 0.011*sin(time*1.6+index*2.7);
        float2 aa = max(fwidth(float2(x,uv.y)),float2(0.00001));
        float depth = top-uv.y;
        float opening = band(fract(x),0.5,0.369,aa.x)*saturate(0.5+depth/aa.y);
        float frame = band(depth,0.012,0.003,aa.y);
        float rows = band(fract(uv.y*57.0),0.5,0.062,aa.y*57.0);
        opening *= 1.0-0.82*frame;
        opening *= 1.0-0.18*rows*(1.0-smoothstep(0.22,0.45,aa.y*57.0));
        return float4(0,0,0,1.0-opening);
    }
    if (fx == 14) {
        float r = length(uv);
        float aa = max(fwidth(r),0.00001);
        float a = band(r,0.755,0.166,aa);
        float edge = band(r,0.755,0.152,aa);
        float rail = band(abs(r-0.755),0.052,0.003,aa);
        float beam = saturate(1.0-abs(r-0.755)*6.5);
        float3 ice = mix(float3(0.03,0.62,0.79),float3(0.83,1,1),sqrt(beam));
        return float4(ice*edge*(1.0-0.30*rail),a);
    }
    float2 p = uv-0.5;
    float r = length(p);
    float aa = max(fwidth(r),0.00001);
    float key = 0.5 + 0.5*dot(p,float2(-0.45,0.89))/max(0.02,r);
    float cone = smoothstep(0.104,0.26,r)*(1.0-smoothstep(0.25,0.34,r));
    float cap = saturate(1.0-dot(p-float2(-0.032,0.044),p-float2(-0.032,0.044))*105.0);
    float roll = sin(3.141593*saturate((r-0.316)/0.052));
    float value = .052 + cone*(.21+.28*key) + roll*(.105+.14*key) + cap*cap*.25;
    value += (.23+.48*key)*band(r,.384,.004,aa) + .21*band(r,.407,.002,aa);
    value += (.33-.25*key)*band(r,.113,.005,aa) + .14*band(r,.292,.002,aa);
    float coverage = band(r,0.0,0.422,aa);
    if (fx == 13) return float4(float3(mix(0.20,value,coverage)),1);
    return float4(float3(value),coverage);
}

// The back wall tiles in both directions. Work in a local cell even
// across a negative UV seam. Measure the footprint before wrapping.
inline float fixture(float2 uv, float2 origin, float size, float pixel) {
    float2 q = abs(fract(uv-origin+0.5)-0.5);
    float d = max(max(q.x,q.y)-size, min(q.x,q.y)-size*0.24);
    float core = saturate(0.5-d/pixel);
    float edge = band(d,-size*0.05,size*0.05,pixel);
    return core*0.52 + edge*0.28 + 0.16*exp2(-7.0*abs(d)/size);
}

inline float4 redStageSurface(uint fx, float2 uv) {
    float2 aa = max(fwidth(uv),float2(0.00001));
    if (fx == 16) {
        float pixel = max(aa.x,aa.y);
        float light = fixture(uv,float2(.26,.07),.068,pixel)
                    + fixture(uv,float2(.78,.33),.108,pixel)
                    + fixture(uv,float2(.35,.695),.087,pixel)
                    + fixture(uv,float2(.95,.95),.046,pixel);
        return float4(1,1,1,saturate(light));
    }
    if (fx == 17) {
        float2 p = abs(uv-0.5);
        float d = max(max(p.x,p.y)-0.328,min(p.x,p.y)-0.077);
        float pixel = max(fwidth(d),0.00001);
        float halo = exp2(-36.0*abs(d));
        float a = band(d,0.0,0.018,pixel)*0.72 + halo*0.28;
        return float4(1,1,1,a);
    }
    if (fx == 20) {
        float stripe = band(fract(3.0*uv.x),0.29,0.29,3.0*aa.x);
        return float4(1,1,1,stripe);
    }
    if (fx == 18) {
        // A mirrored fan of brushed fins. The outer tip of each blade
        // tapers into the next, with a thin polished edge facing the light.
        float u = uv.x;
        float phase = (uv.y-0.039-u*(0.14+0.52*u))/(0.116-0.063*u);
        float pixel = max(fwidth(phase),0.00001);
        float slot = clamp(floor(phase),0.0,5.0);
        float reach = 0.25+0.144*slot;
        float r = saturate(u/reach);
        float radius = 0.477*(1.0-r*r*r);
        float v = phase-slot-0.5;
        float shell = band(v,0.0,radius,pixel);
        float face = band(v,0.0,radius*0.79,pixel);
        float edge = band(v,0.69*radius,radius*0.078,pixel);
        float steel = 0.13+0.62*smoothstep(-0.09,0.09,v);
        float value = 0.052 + face*steel*(1.0-0.54*r) + 0.44*edge;
        return float4(float3(value),shell);
    }
    // Chamfered centre plate. Use its actual X silhouette for insets.
    float2 p = abs(uv-0.5);
    float inset = min(0.306-abs(p.x-p.y),0.693-(p.x+p.y));
    float pixel = max(fwidth(inset),0.00001);
    float beam = uv.y-0.38*uv.x-0.27;
    float value = 0.17+0.15*uv.y+0.27*exp2(-44.0*beam*beam);
    value += 0.55*band(inset,0.021,0.012,pixel)+0.23*band(inset,0.059,0.003,pixel);
    value *= 0.26+0.74*smoothstep(0.0,0.018,inset);
    return float4(float3(value),1);
}

// Five-point fixtures on the stage, silhouette and reflection on the floor.
// Side strings have one half-tile across and two lights per vertical repeat.
inline float4 starFixture(uint fx, float2 uv) {
    float2 local = (fx == 23) ? uv*2.0 : uv;
    float2 aa = fwidth(local);
    float pixel = max(max(aa.x,aa.y),0.00001);
    float2 p = fract(local)-float2(0.5,0.46);
    p.x = abs(p.x);
    float2 b = float2(0.951057,0.309017);
    float2 c = float2(0.587785,-0.809017);
    float2 axis = dot(p,b) > dot(p,c) ? b : c;
    axis = p.y > dot(p,axis) ? float2(0,1) : axis;
    float across = abs(dot(p,float2(axis.y,-axis.x)));
    float d = 0.46*(dot(p,axis)-0.467) + 0.888*across;
    if (fx == 22) {
        float glow = exp2(-28.0*abs(d+0.036));
        float edge = band(d,-0.038,0.024,pixel);
        return float4(1,1,1,0.30*glow+0.55*edge);
    }
    float shape = saturate(0.5-d/pixel);
    float bevel = band(d,-0.025,0.012,pixel);
    float value = 0.68+0.2*p.y+0.24*bevel;
    return float4(float3(value),shape);
}

inline float4 lightPanels(uint fx, float2 uv) {
    if (fx == 30) {
        // A bank of small jets, gated by the chart's pyro envelope.
        float2 p = uv*float2(3.0,1.0);
        float slot = floor(p.x);
        float width = max(fwidth(p.x),0.00001);
        float h = fract(p.y+0.12*sin(2.1*slot))-0.5;
        float peak = saturate(1.0-2.0*abs(h));
        float d = fract(p.x)-0.5;
        float light = band(d,0.0,0.064*peak,width)*0.63+0.32*exp2(-26.0*d*d);
        return float4(1,1,1,peak*light);
    }
    if (fx == 24) {
        // Defocused pin lights behind the stage. A cell is larger than
        // the halo, so the grid can scroll past the camera without seams.
        float2 p = uv*float2(32,28);
        float2 cell = floor(p);
        float seed = fract(dot(fract(cell*float2(.731,.263)),float2(9.43,7.19)));
        float2 q = fract(p)-0.5+(seed-0.5)*float2(.17,.22);
        float light = exp2(-50.0*dot(q,q))*smoothstep(.54,.96,seed);
        float depth = smoothstep(.08,.47,uv.y);
        return float4(float3(.59,.62,.7)*light,depth*0.69);
    }
    if (fx == 28) {
        float h = 2.0*abs(fract(uv.y)-0.5);
        float3 rgb = mix(float3(.025,.16,.9),float3(.17,.89,.92),smoothstep(.04,.44,h));
        return float4(mix(rgb,float3(.018,.28,.14),smoothstep(.45,1.0,h)),1);
    }
    if (fx == 29) {
        float2 p = fract(uv)-float2(0.37,0.45);
        float r = length(p);
        float aa = max(fwidth(r),0.00001);
        float ring = band(r,0.35,0.012,aa)+0.4*band(r,0.30,0.003,aa);
        float3 color = mix(float3(.89,.38,.07),float3(.71,.02,.38),smoothstep(-.4,.51,p.y));
        return float4(color+ring*float3(.21,.31,.16),1);
    }
    if (fx == 27) {
        float2 p = fract(uv*2.0)-0.5;
        float along = dot(p,float2(.80,-.60));
        float d = dot(p,float2(.60,.80));
        float w = 0.01+0.046*smoothstep(-.3,.33,along);
        float streak = band(d,0.0,w,max(fwidth(d),0.00001));
        float fade = smoothstep(-.38,.26,along)*(1.0-smoothstep(.22,.37,along));
        return float4(float3(streak*fade*.75),1);
    }
    // Two backlit glass panels. Preserve their different physical pitch.
    float x = fx == 25 ? uv.x*2.0 : uv.x;
    float y = fx == 25 ? uv.y : uv.y*2.0;
    float2 aa = max(fwidth(float2(x,y)),float2(0.00001));
    float side = abs(x-0.5);
    float line = fx == 25 ? y-side*0.53+0.74 : y+side*0.76;
    float d = abs(fract(line)-0.5);
    float pixel = aa.y+0.76*aa.x;
    float core = band(d,0.0,0.085,pixel);
    float rim = band(d,0.11,0.012,pixel);
    float sideFade = 1.0-smoothstep(0.30,0.47,side);
    return float4(1,1,1,sideFade*(0.45*core+0.35*rim+0.19*exp2(-32*d*d)));
}

fragment half4 backdrop(VenuePixel f [[stage_in]],texture2d<float> material [[texture(0)]],
   texture2d_array<float> maps [[texture(1)]],
   constant float4 *camera [[buffer(1)]], constant float4 &settings [[buffer(2)]]) {
    constexpr sampler uv(address::repeat,filter::linear,mip_filter::linear,max_anisotropy(2));
    constexpr sampler light(address::clamp_to_edge,filter::linear);
    float t=camera[3].w;
    uint fx = uint(settings.z);
    float2 at=f.uv;
    if(fx==1) at.x += sin(t*0.65+at.y*4)*0.022;
    float4 c;
    if (fx == 15) {
        // clip.w is reciprocal view depth here. Fade only the foreground
        // sections as the camera passes the truss, never the whole set.
        float subject = dot(float3(0,0,1.2)-camera[0].xyz,camera[3].xyz)+camera[0].w;
        c = material.sample(uv,at);
        c.a *= 1.0-smoothstep(1.05,1.44,subject*f.clip.w);
    } else if (fx >= 24) c = lightPanels(fx,at);
    else if (fx >= 21) c = starFixture(fx,at);
    else if (fx >= 16) c = redStageSurface(fx,at);
    else if (fx >= 10) c = synthSurface(fx,at,t);
    else if (fx >= 2) c = emitter(fx,at);
    else c = material.sample(uv,at);
    if(c.a<(fx >= 2 && fx != 15 ? 0.0005 : 0.015)) discard_fragment();
    float3 col=c.rgb*f.color.rgb*settings.y;
    float4 layers=camera[6];
    if(settings.x>0.5) {
       float3 lit=maps.sample(light,f.light,uint(layers.y)).rgb;
       if(layers.z<1.0 && layers.x!=layers.y) {
          lit=mix(maps.sample(light,f.light,uint(layers.x)).rgb,lit,layers.z);
       }
       col*=lit;
       col+=c.rgb*layers.w*float3(0.21,0.07,0.02);
    }
    if(fx==1) col*=0.86+0.14*cos(t*4.2);
    if(settings.w>0.5) col*=layers.w;
    // Reserve highlight headroom on the set itself. Leave skin, clothing,
    // the glass opacity and the gameplay emitters on their own light curves.
    half3 rgb = saturate(half3(col));
    half peak = max(dot(rgb,half3(0.213h,0.715h,0.072h))-0.55h,0.0h);
    return half4(rgb*(1.0h-0.84h*peak*peak),half(c.a*f.color.a));
}
