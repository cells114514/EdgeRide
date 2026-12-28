#pragma once
// OSM contributors, ODbL. tools/pack-roads.py builds this layer from the phone graph.
#include "GzStorage.h"
namespace streetmap {
static int paint(float mx,float my,float c,float s,int cy,float scale){
  const uint16_t colors[]={0x4a6b,0x8c93,0x742f,0x5b8e,0x254f,0x42ec};
  // Each tile may span half a tile beyond its nominal bounds.
  int radius=int(210.f/scale)+515;
  int gx=int(mx)+65536,gy=int(my)+98304;
  int x0=max(0,(gx-radius)/1024),x1=min(127,(gx+radius)/1024);
  int y0=max(0,(gy-radius)/1024),y1=min(191,(gy+radius)/1024);
  int count=0;
  if(!gz_tiles || scale<.025f)return 0;
  for(int ty=y0;ty<=y1;++ty)for(int tx=x0;tx<=x1;++tx){
    const auto* index=gz_tiles+4*(ty*128+tx);
    const auto* body=gz_tiles+24577*4;
    const auto* end=body+navrx::u32(index+4);
    int ox=tx*1024-512-65536,oy=ty*1024-512-98304;
    int x=0,y=0;
    for(auto p=body+navrx::u32(index);p<end;p+=3){
      uint32_t v=p[0]+(p[1]<<8)+(p[2]<<16);
      int k=(v>>20)&7;
      if(scale<.08f && k>2)continue;
      float dx=ox+int(v&1023)*2-mx,dy=oy+int((v>>10)&1023)*2-my;
      int u=160+int(roundf(c*dx-s*dy)),w=cy-int(roundf(s*dx+c*dy));
      if(!(v&0x800000) && max(x,u)>=0 && min(x,u)<320 && max(y,w)>=34 && min(y,w)<203){
        if((u!=x || w!=y) && k<6){
          canvas.drawLine(x,y,u,w,colors[k]);
          if(scale>=.25f && (k==1||k==2||k==4)){
            int ax=abs(w-y)>abs(u-x),ay=1-ax;
            canvas.drawLine(x+ax,y+ay,u+ax,w+ay,colors[k]);
          }
          ++count;
        }
      }
      x=u;y=w;
    }
  }
  return count;
}
static int segments=0;
static bool nearby(){
  auto retained=g_phone.position();
  const auto& f=retained.point;
  if(!f.valid){segments=0;return false;}
#if MULTI_SD
  const auto* region=atlas::active<0?nullptr:&atlas::regions[atlas::active];
  bool covered=region && region->covers(f.lon,f.lat);
  double sx=covered?region->sx:102300,sy=covered?region->sy:110750;
  float mx=covered?(f.lon-region->lon)*sx:0,my=covered?(f.lat-region->lat)*sy:0;
  const char* title=covered?region->label:"周边地图";
#else
  constexpr double sx=102300,sy=110750;
  const char* title="周边地图";
  bool covered=f.lat>=22.48 && f.lat<=24.22 && f.lon>=112.92 && f.lon<=114.18;
  float mx=(f.lon-113.55)*102300,my=(f.lat-23.35)*110750;
#endif
  uint32_t age=millis()-f.lastUpdateMs;
  bool moving=isfinite(f.heading) && f.speed>=1.5f;
  bool up=!city::northUp && !city::overview && moving;
  float angle=up?f.heading*PI/180:0;
  float scale=city::overview?.16f:city::zoom==1?1.1f:city::zoom==2?.26f:.52f;
  float c=cosf(angle)*scale,s=sinf(angle)*scale;
  int cy=up?143:118;
  canvas.fillRect(0,0,197,33,BG);
  label(10,16,retained.updating(millis())?"定位更新中":title,MINT);
  label(188,16,age>=15000?"上次位置":String("±")+int(f.hAcc)+" m",age>=5000?GOLD:WHITE,2);
  canvas.setClipRect(0,34,320,169);
  canvas.fillRect(0,34,320,169,CARD);
  segments=covered?paint(mx,my,c,s,cy,scale):0;
#if MULTI_SD
  if(!segments){
    String message="超出地图范围";
    if(covered)message="附近暂无道路数据";
    else if(!atlas::count)message="请检查 SD 卡地图目录";
    else if(atlas::buf)message=String(atlas::regions[atlas::target].label)+" 加载 "+int(100*atlas::pos/atlas::len)+"%";
    else if(atlas::candidate>=0)message=atlas::target!=atlas::candidate?"正在切换地图":"地图加载失败";
    label(160,58,message,GOLD,1);
  }
#else
  if(!segments)label(160,58,!gz_tiles?"广州地图未加载":covered?"附近暂无道路数据":"超出广州地图范围",GOLD,1);
#endif
  auto track=ride.track();
  int lastX=0,lastY=0;
  for(int i=0;i<ride.trackCount();++i){
    float dx=(track[i].lon-f.lon)*sx,dy=(track[i].lat-f.lat)*sy;
    int x=160+int(c*dx-s*dy),y=cy-int(s*dx+c*dy);
    if(i && max(x,lastX)>=0 && min(x,lastX)<320 && max(y,lastY)>=34 && min(y,lastY)<203)
      canvas.drawLine(lastX,lastY,x,y,MINT);
    lastX=x;lastY=y;
  }
  canvas.fillCircle(160,cy,12,BG);
  canvas.drawCircle(160,cy,12,WHITE);
  if(age<5000 && moving){
    float h=f.heading*PI/180-angle,dx=sinf(h),dy=-cosf(h);
    canvas.fillTriangle(160+11*dx,cy+11*dy,160-7*dx+8*dy,cy-7*dy-8*dx,160-7*dx-8*dy,cy-7*dy+8*dx,MINT);
  }else canvas.fillCircle(160,cy,7,age>=20000?0x94b2:age>=5000?0x3496:BLUE);
  int metres=scale>1?50:scale>.5?100:scale>.2?200:300;
  int width=int(metres*scale);
  canvas.fillRoundRect(5,169,width+16,31,4,BG);
  label(13+width/2,180,String(metres)+" m",WHITE,1);
  canvas.drawFastHLine(13,194,width,WHITE);
  for(int x:{13,13+width})canvas.drawFastVLine(x,190,5,WHITE);
  canvas.clearClipRect();
  label(10,221,up?"跟随":"北向上",MINT);
  segment::value(123,221,!wheelSource && age>=5000?"--":String(ride.state().speed*3.6,1),"km/h",22,113);
  segment::value(310,221,String(ride.state().distance/1000.,2),"km",22,121,MINT,2);
  return true;
}
}
