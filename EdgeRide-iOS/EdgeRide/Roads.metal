#include <metal_stdlib>
using namespace metal;

struct RoadVertex {
    float4 position [[position]];
    float2 local;
    float length;
    float halfWidth;
    float4 color;
    float density;
};

// World positions are in local metres. Expand each segment in screen points
// so line widths stay constant through a pinch, with round caps at both ends.
vertex RoadVertex roadVertex(uint id [[vertex_id]],
                             const device float4 *roads [[buffer(0)]],
                             constant float4 *camera [[buffer(1)]],
                             constant float4 *style [[buffer(2)]]) {
    float4 edge=roads[id/6];
    float2 a=(edge.xy-camera[0].xy)*camera[0].z;
    float2 delta=(edge.zw-edge.xy)*camera[0].z;
    float len=length(delta);
    float2 axis=len>0.0001f ? delta/len:float2(1,0);
    float2 normal=float2(-axis.y,axis.x);
    uint i=id%6;
    float extent=style[1].x*0.5f+1.0f/camera[0].w;
    float2 local=float2((i==1 || i==4 || i==5) ? len+extent:-extent,
                        (i==2 || i==3 || i==5) ? extent:-extent);
    float2 pixel=a+local.x*axis+local.y*normal;
    return {float4(pixel*camera[1].xy,0,1),local,len,style[1].x*0.5f,style[0],camera[0].w};
}

fragment float4 roadFragment(RoadVertex v [[stage_in]]) {
    float2 d=float2(v.local.x-clamp(v.local.x,0.0f,v.length),v.local.y);
    float alpha=saturate((v.halfWidth-length(d))*v.density+0.5f);
    return float4(v.color.rgb,alpha);
}
