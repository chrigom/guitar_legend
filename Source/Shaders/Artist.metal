#include <metal_stdlib>
using namespace metal;
float4 cubicWeights(float t) {
  float t2=t*t,t3=t2*t;
  return float4(-.5*t+t2-.5*t3, 1.-2.5*t2+1.5*t3, .5*t+2.*t2-1.5*t3, -.5*t2+.5*t3);
}
// Reconstruct the RGBA material once per outfit. Filtering premultiplied
// colour keeps transparent hair and makeup texels out of visible skin.
kernel void refineFabric(texture2d<float,access::read> src [[texture(0)]],
    texture2d<float,access::write> dst [[texture(1)]], uint2 xy [[thread_position_in_grid]]) {
  float2 at=(float2(xy)+.5)*.5-.5;
  float4 wx=cubicWeights(fract(at.x)),wy=cubicWeights(fract(at.y));
  int2 base=int2(floor(at)),limit=int2(src.get_width(),src.get_height())-1;
  float4 sample=0.,lo=1.,hi=0.,mean=0.;
  for (int j=0;j<4;j++) {
    for (int i=0;i<4;i++) {
      float4 p=src.read(uint2(clamp(base+int2(i-1,j-1),int2(0),limit)));
      p.rgb*=p.a;
      sample+=p*(wx[i]*wy[j]);
      if(i>0 && i<3 && j>0 && j<3) {
        lo=min(lo,p);
        hi=max(hi,p);
        mean+=p*.25;
      }
    }
  }
  // Limit sharpening to the local colour envelope; inked contours and
  // point-sized glints must not develop bright rings.
  sample.rgb+=(sample.rgb-mean.rgb)*.22;
  sample=clamp(sample,lo,hi);
  if(sample.a>.001) sample.rgb/=sample.a;
  dst.write(saturate(sample),xy);
}
struct ArtistVertex {
    packed_float3 position;
    packed_short4 normal;
    packed_short2 uv;
    packed_uchar4 weights;
    packed_uchar4 bones;
};
struct ArtistPixel {
    float4 clip [[position]];
    float3 normal;
    float2 uv [[centroid_perspective]];
    float3 view;
    float occlusion;
};
vertex ArtistPixel dressed(uint id [[vertex_id]],device const ArtistVertex *vertices [[buffer(0)]],
    constant float4 *joints [[buffer(1)]], constant float4 *camera [[buffer(2)]]) {
    ArtistVertex v=vertices[id];
    float3 pos=0, normal=0;
    float4 p=float4(float3(v.position),1);
    float3 n=float3(short4(v.normal).xyz)/32767.0;
    float4 weights=float4(uchar4(v.weights));
    weights/=max(dot(weights,float4(1)),1.0);
    uchar4 indices=uchar4(v.bones);
    for (uint j=0;j<4;++j) {
        if (weights[j]==0) continue;
        uint k=uint(indices[j])*3;
        float4 a=joints[k],b=joints[k+1],c=joints[k+2];
        pos += float3(dot(a,p),dot(b,p),dot(c,p))*weights[j];
        normal += float3(dot(a.xyz,n),dot(b.xyz,n),dot(c.xyz,n))*weights[j];
    }
    float3 delta=pos-camera[0].xyz;
    float depth=dot(delta,camera[3].xyz)+camera[0].w;
    float x=dot(delta,camera[1].xyz)*camera[1].w;
    float y=dot(delta,camera[2].xyz)*camera[2].w;
    ArtistPixel o;
    o.clip=float4(x,y+camera[5].w*depth,depth-0.1,depth);
    o.normal=normalize(normal);
    o.uv=float2(short2(v.uv)) / 16384.0;
    o.view=-delta-camera[3].xyz*camera[0].w;
    o.occlusion=float(short4(v.normal).w)/32767.0;
    return o;
}
float grain(float2 uv) {
    float3 p=fract(float3(uv.xyx)*float3(0.1031,0.1030,0.0973));
    p+=dot(p,p.yzx+33.33);
    return fract((p.x+p.y)*p.z);
}
float softNoise(float2 uv) {
    float2 cell=floor(uv);
    float2 f=fract(uv);
    f=f*f*(3.0-2.0*f);
    return mix(mix(grain(cell),grain(cell+float2(1,0)),f.x),
               mix(grain(cell+float2(0,1)),grain(cell+1.0),f.x),f.y);
}
float weave(float x,float phase) {
    // Analytic attenuation prevents sparkling when the camera recedes.
    float visibility=1.0-smoothstep(0.25,0.55,fwidth(x));
    return visibility*sin(x*6.2831853+phase);
}
float3 paletteAt(texture2d<float> mask,constant float4 *dyes,float2 uv) {
    constexpr sampler indexUV(address::repeat,filter::nearest);
    uint index=uint(round(mask.sample(indexUV,uv).r*255.0));
    return dyes[min(index,31u)].rgb;
}
fragment half4 cloth(ArtistPixel f [[stage_in]],texture2d<float> material [[texture(0)]],
     texture2d<float> mask [[texture(1)]],texture2d<float> makeup [[texture(2)]],
     constant float4 *dyes [[buffer(0)]],
     constant float4 *camera [[buffer(1)]],constant uint2 &settings [[buffer(2)]]) {
    uint part=settings.x;
    constexpr sampler linearUV(address::repeat,filter::linear,mip_filter::linear,max_anisotropy(4));
    constexpr sampler indexUV(address::repeat,filter::nearest);
    float4 surface=material.sample(linearUV,f.uv,bias(0.1));
    // A hard alpha test defeats geometric MSAA inside the silhouette.
    // Keep the same contour at .44 and soften only the covered pixel.
    float coverage=settings.y>1 ? saturate(0.5+(surface.a-0.44)/clamp(fwidth(surface.a),0.015,0.88))
                                : step(0.44,surface.a);
    if (coverage<=0.0) discard_fragment();
    uint slot=uint(round(mask.sample(indexUV,f.uv).r*255.0));
    float3 dye=dyes[min(slot,31u)].rgb;
    float4 paint=part==6 ? makeup.sample(linearUV,f.uv) : float4(0);
    float3 n=normalize(f.normal);
    float3 L=normalize(float3(-0.4,-0.75,0.8));
    if (camera[4].w<0.5) {
        float key=max(0.0,dot(n,L));
        float rim=pow(max(0.0,dot(n,normalize(float3(.55,.35,.85)))),2.0);
        float3 lighting=0.59+camera[4].rgb*(key*0.70+rim*0.6);
        return half4(half3(saturate(mix(surface.rgb*dye,paint.rgb,paint.a)*lighting+camera[4].rgb*(rim*0.10))),half(coverage));
    }

    // Indexed masks store dye IDs. Interpolate the four resulting colors,
    // never the indices (that would leak skin colors across fabric seams).
    float2 dims=float2(mask.get_width(),mask.get_height());
    float2 cell=f.uv*dims-0.5;
    float2 lo=(floor(cell)+0.5)/dims;
    float2 step=1.0/dims;
    float2 g=fract(cell);
    dye=mix(mix(paletteAt(mask,dyes,lo),paletteAt(mask,dyes,lo+float2(step.x,0)),g.x),
            mix(paletteAt(mask,dyes,lo+float2(0,step.y)),paletteAt(mask,dyes,lo+step),g.x),g.y);
    float3 ArtistV=normalize(f.view);
    if(part==2 && dot(n,ArtistV)<0.0) n=-n;
    float3 H=normalize(ArtistV+L);
    float3 stage=camera[4].rgb;
    float3 keyLight=mix(float3(1.0,.95,.9),stage,0.67);
    float3 backLight=normalize(float3(.62,.44,.74));
    float3 base=mix(surface.rgb*dye,paint.rgb,paint.a);
    float luma=dot(surface.rgb,float3(.21,.72,.07));
    float3 dx=-dfdx(f.view),dy=-dfdy(f.view);
    float3 tx=cross(dy,n),ty=cross(n,dx);
    float det=dot(tx,dx);
    float3 slope=sign(det)*(dfdx(luma)*tx+dfdy(luma)*ty);
    float3 bumped=normalize(max(abs(det),1e-10)*n-0.00086*slope);
    float2 uv=f.uv;
    float fibers=weave(uv.x*143.0,sin(uv.y*8.0)*2.8);
    float crossThreads=weave(uv.y*168.0,uv.x*5.0);
    float fine=weave(uv.x*355.0,uv.y*32.0);
    float fleck=(softNoise(uv*318.0)-0.5)*(1.0-smoothstep(.35,1.4,length(fwidth(uv)*318.0)));
    float broad=softNoise(uv*38.0)-0.5;
    bool skin=slot==26;
    bool eye=(part==1 || part==6) && slot==27;
    bool hair=slot==3 || slot==4 || part==2;
    bool chrome=(part==3 && slot==0) || (part==4 && !skin);
    bool gloss=part==3 || chrome || eye;
    float normalMix=skin ? 0.20 : (hair ? .35 : (gloss ? .54 : .4));
    n=normalize(mix(n,bumped,normalMix));
    float nv=saturate(dot(n,ArtistV));
    float nl=dot(n,L);
    float key=max(0.0,nl);
    float edge=pow(1.0-nv,2.4);
    float rim=pow(saturate(dot(n,backLight)),2.0);
    float shininess=skin ? 22.0:(gloss ? 84.0:12.0);
    float spec=pow(saturate(dot(n,H)),shininess);
    float specLevel=skin ? .095:(gloss ? .48:.025);
    float3 ambient=mix(float3(.35,.29,.29),float3(.65,.68,.77),n.z*.5+.5);
    float3 fill=float3(.12,.15,.23)*saturate(dot(n,normalize(float3(.65,-.3,.19))));
    float3 scatter=0.0;
    if(skin) {
        key=saturate((nl+.26)/1.26);
        base*=float3(1.015,.973,.959)*(1.0+fleck*.055+broad*.022);
        scatter=float3(.13,.041,.018)*rim + float3(.073,.021,.009)*saturate(1.0-key);
    } else if(eye) {
        specLevel=.8;
        base*=1.11;
        scatter+=float3(.6,.79,.96)*pow(saturate(dot(n,H)),128.0);
    } else if(hair) {
        float silk=1.0+fibers*.13+fine*.08+broad*.24+fleck*.08;
        base*=silk*float3(.9,.91,.94);
        float3 axis=normalize(float3(.03,.07,1));
        float strand=saturate(1.0-abs(dot(normalize(H+n*0.25),axis)-.36));
        float sheen=pow(strand,15.0)*(.62+.38*fibers);
        specLevel=.082;
        scatter+=mix(base,float3(1,.84,.68),.2)*(sheen*.43+rim*.27+edge*.13);
    } else if(gloss) {
        float3 R=reflect(-ArtistV,n);
        float strip=pow(saturate(1.0-abs(R.z-.38)),26.0);
        float reflection=(.055+edge*.31+strip*.48);
        scatter+=mix(float3(.55,.73,1),float3(1,.91,.72),R.z*.5+.5)*reflection*(chrome ? 1.0:.52);
        specLevel=chrome ? .86:.35;
        base*=1.0+fleck*.025;
    } else {
        base*=1.0+(fibers+crossThreads)*.041+fleck*.08+broad*.038;
        scatter+=float3(.09,.084,.08)*edge;
    }
    float3 direct=keyLight*(key*.71+rim*.45);
    float3 lit=base*(ambient+direct+fill)*f.occlusion;
    float3 color=lit+scatter+keyLight*(spec*specLevel+rim*.1+edge*.032);
    float3 excess=max(color-.82,0.0);
    color=min(.82,color)+.18*(1.0-exp(-excess/.18));
    return half4(half3(saturate(color)),half(coverage));
}
